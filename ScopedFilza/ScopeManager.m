//
//  ScopeManager.m
//  ScopedFilza
//

#import "ScopeManager.h"
#import "Localization.h"
#import "WQAccess.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <zlib.h>
#import <dlfcn.h>
#import <spawn.h>
#import <sys/wait.h>

@implementation SFClipboardItem
@end

@implementation SFClipboard

+ (instancetype)sharedClipboard {
    static SFClipboard *s_clip = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_clip = [[SFClipboard alloc] init];
    });
    return s_clip;
}

- (void)copyItemAtPath:(NSString *)path name:(NSString *)name isDirectory:(BOOL)isDir {
    SFClipboardItem *item = [[SFClipboardItem alloc] init];
    item.sourcePath = path;
    item.name = name;
    item.isDirectory = isDir;
    item.isCut = NO;
    self.currentItem = item;
}

- (void)cutItemAtPath:(NSString *)path name:(NSString *)name isDirectory:(BOOL)isDir {
    SFClipboardItem *item = [[SFClipboardItem alloc] init];
    item.sourcePath = path;
    item.name = name;
    item.isDirectory = isDir;
    item.isCut = YES;
    self.currentItem = item;
}

- (void)clear {
    self.currentItem = nil;
}

- (BOOL)hasItem {
    return self.currentItem != nil && self.currentItem.sourcePath.length > 0;
}

@end

@implementation ScopedFolder

+ (instancetype)folderWithNameVI:(NSString *)nameVI
                          nameEN:(NSString *)nameEN
                            path:(NSString *)path
                        iconName:(NSString *)iconName
                      subtitleVI:(NSString *)subtitleVI
                      subtitleEN:(NSString *)subtitleEN {
    ScopedFolder *f = [[ScopedFolder alloc] init];
    f.nameVI = nameVI;
    f.nameEN = nameEN;
    f.path = path;
    f.iconName = iconName;
    f.subtitleVI = subtitleVI;
    f.subtitleEN = subtitleEN;
    f.isSystemScope = YES;
    return f;
}

- (NSString *)displayName {
    return LOC(self.nameVI, self.nameEN);
}

- (NSString *)displaySubtitle {
    return LOC(self.subtitleVI, self.subtitleEN);
}

@end

#pragma mark - Zip Structures & Helpers (Native zlib Engine)

#pragma pack(push, 1)
struct SFZipLocalFileHeader {
    uint32_t signature;       // 0x04034b50
    uint16_t versionNeeded;   // 20
    uint16_t flags;           // 0
    uint16_t method;          // 0 = store, 8 = deflate
    uint16_t modTime;
    uint16_t modDate;
    uint32_t crc32;
    uint32_t compSize;
    uint32_t uncompSize;
    uint16_t nameLen;
    uint16_t extraLen;
};

struct SFZipCentralDirectoryHeader {
    uint32_t signature;       // 0x02014b50
    uint16_t versionMadeBy;
    uint16_t versionNeeded;
    uint16_t flags;
    uint16_t method;
    uint16_t modTime;
    uint16_t modDate;
    uint32_t crc32;
    uint32_t compSize;
    uint32_t uncompSize;
    uint16_t nameLen;
    uint16_t extraLen;
    uint16_t commentLen;
    uint16_t diskStart;
    uint16_t intAttrs;
    uint32_t extAttrs;
    uint32_t localHeaderOffset;
};

struct SFZipEndOfCentralDirectory {
    uint32_t signature;       // 0x06054b50
    uint16_t diskNumber;
    uint16_t startDisk;
    uint16_t entriesOnDisk;
    uint16_t totalEntries;
    uint32_t centralDirSize;
    uint32_t centralDirOffset;
    uint16_t commentLen;
};
#pragma pack(pop)

@interface SFZipEntryInfo : NSObject
@property (nonatomic, copy) NSString *relPath;
@property (nonatomic, copy) NSString *fullPath;
@property (nonatomic, assign) BOOL isDir;
@property (nonatomic, assign) uint32_t crc;
@property (nonatomic, assign) uint32_t compSize;
@property (nonatomic, assign) uint32_t uncompSize;
@property (nonatomic, assign) uint32_t localHeaderOffset;
@property (nonatomic, assign) uint16_t method;
@end

@implementation SFZipEntryInfo
@end

static BOOL unzip_with_zlib(NSString *zipPath, NSString *destDir, NSString **errorText) {
    FILE *fp = fopen(zipPath.fileSystemRepresentation, "rb");
    if (!fp) {
        if (errorText) *errorText = LOC(@"Không thể mở tệp ZIP để đọc", @"Could not open ZIP file for reading");
        return NO;
    }
    
    fseek(fp, 0, SEEK_END);
    long fileSize = ftell(fp);
    if (fileSize < (long)sizeof(struct SFZipEndOfCentralDirectory)) {
        fclose(fp);
        if (errorText) *errorText = LOC(@"Tệp ZIP không hợp lệ hoặc quá nhỏ", @"Invalid or truncated ZIP file");
        return NO;
    }
    
    long readSize = (fileSize < 65557) ? fileSize : 65557;
    long startPos = fileSize - readSize;
    if (fseek(fp, startPos, SEEK_SET) != 0) {
        fclose(fp);
        return NO;
    }
    
    uint8_t *tailBuf = (uint8_t *)malloc((size_t)readSize);
    if (!tailBuf) {
        fclose(fp);
        return NO;
    }
    
    if (fread(tailBuf, 1, (size_t)readSize, fp) != (size_t)readSize) {
        free(tailBuf);
        fclose(fp);
        return NO;
    }
    
    long eocdPos = -1;
    for (long i = readSize - (long)sizeof(struct SFZipEndOfCentralDirectory); i >= 0; i--) {
        uint32_t sig = 0;
        memcpy(&sig, tailBuf + i, 4);
        if (sig == 0x06054b50) {
            eocdPos = startPos + i;
            break;
        }
    }
    free(tailBuf);
    
    if (eocdPos < 0) {
        fclose(fp);
        if (errorText) *errorText = LOC(@"Không tìm thấy cấu trúc Central Directory của ZIP", @"End of Central Directory record not found");
        return NO;
    }
    
    fseek(fp, eocdPos, SEEK_SET);
    struct SFZipEndOfCentralDirectory eocd;
    if (fread(&eocd, sizeof(eocd), 1, fp) != 1) {
        fclose(fp);
        if (errorText) *errorText = LOC(@"Lỗi đọc cấu trúc End of Central Directory", @"Failed to read End of Central Directory");
        return NO;
    }
    
    fseek(fp, eocd.centralDirOffset, SEEK_SET);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:nil];
    
    for (uint16_t i = 0; i < eocd.totalEntries; i++) {
        struct SFZipCentralDirectoryHeader cd;
        if (fread(&cd, sizeof(cd), 1, fp) != 1 || cd.signature != 0x02014b50) {
            break;
        }
        
        char *filenameBuf = (char *)malloc(cd.nameLen + 1);
        if (!filenameBuf) break;
        if (cd.nameLen > 0) {
            if (fread(filenameBuf, cd.nameLen, 1, fp) != 1) {
                free(filenameBuf);
                break;
            }
        }
        filenameBuf[cd.nameLen] = '\0';
        NSString *relPath = [NSString stringWithUTF8String:filenameBuf];
        if (!relPath) {
            relPath = [NSString stringWithCString:filenameBuf encoding:NSISOLatin1StringEncoding];
        }
        free(filenameBuf);
        
        if (cd.extraLen > 0) fseek(fp, cd.extraLen, SEEK_CUR);
        if (cd.commentLen > 0) fseek(fp, cd.commentLen, SEEK_CUR);
        
        long nextCDPos = ftell(fp);
        
        if (!relPath.length || [relPath containsString:@"__MACOSX"] || [relPath hasPrefix:@"."]) {
            fseek(fp, nextCDPos, SEEK_SET);
            continue;
        }
        
        relPath = [relPath stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
        while ([relPath hasPrefix:@"/"]) {
            relPath = [relPath substringFromIndex:1];
        }
        if (!relPath.length) {
            fseek(fp, nextCDPos, SEEK_SET);
            continue;
        }
        
        NSString *outPath = [destDir stringByAppendingPathComponent:relPath];
        
        if ([relPath hasSuffix:@"/"] || (cd.extAttrs & 0x10)) {
            [fm createDirectoryAtPath:outPath withIntermediateDirectories:YES attributes:nil error:nil];
            fseek(fp, nextCDPos, SEEK_SET);
            continue;
        }
        
        [fm createDirectoryAtPath:outPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        
        fseek(fp, cd.localHeaderOffset, SEEK_SET);
        struct SFZipLocalFileHeader lfh;
        if (fread(&lfh, sizeof(lfh), 1, fp) == 1 && lfh.signature == 0x04034b50) {
            fseek(fp, lfh.nameLen + lfh.extraLen, SEEK_CUR);
            
            if (cd.compSize == 0 && cd.uncompSize == 0) {
                FILE *outFp = fopen(outPath.fileSystemRepresentation, "wb");
                if (outFp) fclose(outFp);
            } else if (cd.method == 0) {
                FILE *outFp = fopen(outPath.fileSystemRepresentation, "wb");
                if (outFp) {
                    const size_t bufSize = 65536;
                    uint8_t *buf = (uint8_t *)malloc(bufSize);
                    if (buf) {
                        uint32_t remaining = cd.compSize;
                        while (remaining > 0) {
                            size_t toRead = remaining > bufSize ? bufSize : remaining;
                            size_t readBytes = fread(buf, 1, toRead, fp);
                            if (readBytes == 0) break;
                            fwrite(buf, 1, readBytes, outFp);
                            remaining -= (uint32_t)readBytes;
                        }
                        free(buf);
                    }
                    fclose(outFp);
                }
            } else if (cd.method == 8) {
                uint8_t *compBuf = (uint8_t *)malloc(cd.compSize);
                if (compBuf) {
                    if (fread(compBuf, 1, cd.compSize, fp) == cd.compSize) {
                        uint8_t *uncompBuf = (uint8_t *)malloc(cd.uncompSize);
                        if (uncompBuf) {
                            z_stream strm;
                            memset(&strm, 0, sizeof(strm));
                            strm.next_in = compBuf;
                            strm.avail_in = cd.compSize;
                            strm.next_out = uncompBuf;
                            strm.avail_out = cd.uncompSize;
                            if (inflateInit2(&strm, -MAX_WBITS) == Z_OK || inflateInit(&strm) == Z_OK) {
                                int infRes = inflate(&strm, Z_FINISH);
                                if (infRes == Z_STREAM_END || infRes == Z_OK) {
                                    FILE *outFp = fopen(outPath.fileSystemRepresentation, "wb");
                                    if (outFp) {
                                        fwrite(uncompBuf, 1, strm.total_out, outFp);
                                        fclose(outFp);
                                    }
                                }
                                inflateEnd(&strm);
                            }
                            free(uncompBuf);
                        }
                    }
                    free(compBuf);
                }
            }
        }
        
        fseek(fp, nextCDPos, SEEK_SET);
    }
    
    fclose(fp);
    return YES;
}

static BOOL zip_with_zlib(NSString *srcPath, NSString *destZipPath, NSString **errorText) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:srcPath isDirectory:&isDir]) {
        if (errorText) *errorText = LOC(@"Tệp hoặc thư mục nguồn không tồn tại", @"Source item does not exist");
        return NO;
    }
    
    NSMutableArray<SFZipEntryInfo *> *entries = [NSMutableArray array];
    NSString *topItemName = srcPath.lastPathComponent;
    
    if (!isDir) {
        SFZipEntryInfo *info = [[SFZipEntryInfo alloc] init];
        info.relPath = topItemName;
        info.fullPath = srcPath;
        info.isDir = NO;
        info.method = 0;
        [entries addObject:info];
    } else {
        SFZipEntryInfo *rootDir = [[SFZipEntryInfo alloc] init];
        rootDir.relPath = [topItemName stringByAppendingString:@"/"];
        rootDir.fullPath = srcPath;
        rootDir.isDir = YES;
        rootDir.method = 0;
        [entries addObject:rootDir];
        
        NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:srcPath];
        for (NSString *sub in enumerator) {
            if ([sub containsString:@"__MACOSX"] || [sub hasPrefix:@"."]) continue;
            NSString *full = [srcPath stringByAppendingPathComponent:sub];
            BOOL subIsDir = NO;
            [fm fileExistsAtPath:full isDirectory:&subIsDir];
            
            NSString *cleanSub = [sub stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
            NSString *rel = [topItemName stringByAppendingPathComponent:cleanSub];
            rel = [rel stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
            if (subIsDir && ![rel hasSuffix:@"/"]) rel = [rel stringByAppendingString:@"/"];
            
            SFZipEntryInfo *info = [[SFZipEntryInfo alloc] init];
            info.relPath = rel;
            info.fullPath = full;
            info.isDir = subIsDir;
            info.method = 0;
            [entries addObject:info];
        }
    }
    
    FILE *fp = fopen(destZipPath.fileSystemRepresentation, "wb");
    if (!fp) {
        if (errorText) *errorText = LOC(@"Không thể tạo tệp ZIP đích để ghi", @"Could not create destination ZIP file");
        return NO;
    }
    
    for (SFZipEntryInfo *entry in entries) {
        entry.localHeaderOffset = (uint32_t)ftell(fp);
        const char *nameUtf8 = [entry.relPath UTF8String];
        uint16_t nameLen = (uint16_t)strlen(nameUtf8);
        
        if (entry.isDir) {
            struct SFZipLocalFileHeader lfh;
            memset(&lfh, 0, sizeof(lfh));
            lfh.signature = 0x04034b50;
            lfh.versionNeeded = 20;
            lfh.method = 0;
            lfh.nameLen = nameLen;
            fwrite(&lfh, sizeof(lfh), 1, fp);
            fwrite(nameUtf8, 1, nameLen, fp);
            entry.crc = 0;
            entry.compSize = 0;
            entry.uncompSize = 0;
            entry.method = 0;
        } else {
            NSData *data = [NSData dataWithContentsOfFile:entry.fullPath];
            uint32_t uncompSize = (uint32_t)data.length;
            uint32_t crc = (uint32_t)crc32(0L, (const Bytef *)data.bytes, uncompSize);
            
            uint8_t *compBuf = NULL;
            uint32_t compSize = 0;
            uint16_t method = 0;
            
            if (uncompSize > 0) {
                uLongf destLen = (uLongf)(uncompSize * 1.1 + 128);
                compBuf = (uint8_t *)malloc(destLen);
                z_stream strm;
                memset(&strm, 0, sizeof(strm));
                if (compBuf && deflateInit2(&strm, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) == Z_OK) {
                    strm.next_in = (Bytef *)data.bytes;
                    strm.avail_in = uncompSize;
                    strm.next_out = compBuf;
                    strm.avail_out = (uInt)destLen;
                    deflate(&strm, Z_FINISH);
                    compSize = (uint32_t)strm.total_out;
                    deflateEnd(&strm);
                    method = 8;
                } else {
                    if (compBuf) free(compBuf);
                    compBuf = NULL;
                    compSize = uncompSize;
                    method = 0;
                }
            }
            
            struct SFZipLocalFileHeader lfh;
            memset(&lfh, 0, sizeof(lfh));
            lfh.signature = 0x04034b50;
            lfh.versionNeeded = 20;
            lfh.method = method;
            lfh.crc32 = crc;
            lfh.compSize = compSize;
            lfh.uncompSize = uncompSize;
            lfh.nameLen = nameLen;
            fwrite(&lfh, sizeof(lfh), 1, fp);
            fwrite(nameUtf8, 1, nameLen, fp);
            
            if (method == 8 && compBuf) {
                fwrite(compBuf, 1, compSize, fp);
                free(compBuf);
            } else if (uncompSize > 0) {
                fwrite(data.bytes, 1, uncompSize, fp);
            }
            
            entry.crc = crc;
            entry.compSize = compSize;
            entry.uncompSize = uncompSize;
            entry.method = method;
        }
    }
    
    uint32_t centralDirOffset = (uint32_t)ftell(fp);
    for (SFZipEntryInfo *entry in entries) {
        const char *nameUtf8 = [entry.relPath UTF8String];
        uint16_t nameLen = (uint16_t)strlen(nameUtf8);
        
        struct SFZipCentralDirectoryHeader cdh;
        memset(&cdh, 0, sizeof(cdh));
        cdh.signature = 0x02014b50;
        cdh.versionMadeBy = 20;
        cdh.versionNeeded = 20;
        cdh.method = entry.method;
        cdh.crc32 = entry.crc;
        cdh.compSize = entry.compSize;
        cdh.uncompSize = entry.uncompSize;
        cdh.nameLen = nameLen;
        cdh.extAttrs = entry.isDir ? 0x10 : 0x20;
        cdh.localHeaderOffset = entry.localHeaderOffset;
        
        fwrite(&cdh, sizeof(cdh), 1, fp);
        fwrite(nameUtf8, 1, nameLen, fp);
    }
    
    uint32_t centralDirSize = (uint32_t)ftell(fp) - centralDirOffset;
    
    struct SFZipEndOfCentralDirectory eocd;
    memset(&eocd, 0, sizeof(eocd));
    eocd.signature = 0x06054b50;
    eocd.entriesOnDisk = (uint16_t)entries.count;
    eocd.totalEntries = (uint16_t)entries.count;
    eocd.centralDirSize = centralDirSize;
    eocd.centralDirOffset = centralDirOffset;
    fwrite(&eocd, sizeof(eocd), 1, fp);
    
    fclose(fp);
    return YES;
}

@interface ScopeManager ()
@property (nonatomic, strong) ScopedFolder *internalDocumentsFolder;
@property (nonatomic, strong) NSMutableArray<ScopedFolder *> *folders;
@end

@implementation ScopeManager

+ (instancetype)sharedManager {
    static ScopeManager *s_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_instance = [[ScopeManager alloc] init];
    });
    return s_instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _folders = [NSMutableArray array];
        [self loadDefaultScopes];
    }
    return self;
}

+ (NSString *)appDocumentsPath {
    NSString *docsPath = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByStandardizingPath];
    if ([docsPath hasPrefix:@"/var/"]) {
        docsPath = [@"/private" stringByAppendingString:docsPath];
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:docsPath withIntermediateDirectories:YES attributes:nil error:nil];
    return docsPath;
}

- (void)loadDefaultScopes {
    // 0. App Internal Documents (Thư viện nội bộ của ứng dụng)
    NSString *docsPath = [ScopeManager appDocumentsPath];

    _internalDocumentsFolder = [ScopedFolder folderWithNameVI:@"Thư viện nội bộ"
                                                       nameEN:@"App Documents"
                                                         path:docsPath
                                                     iconName:@"folder.fill"
                                                   subtitleVI:@"Thư mục Documents nội bộ của ứng dụng"
                                                   subtitleEN:@"App's internal Documents directory"];

    // 1. Shared App Groups (/var/mobile/Containers/Shared/AppGroup)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Nhóm ứng dụng dùng chung"
                                                nameEN:@"Shared App Groups"
                                                  path:@"/private/var/mobile/Containers/Shared/AppGroup"
                                              iconName:@"person.2.square.stack.fill"
                                            subtitleVI:@"/var/mobile/Containers/Shared/AppGroup"
                                            subtitleEN:@"/var/mobile/Containers/Shared/AppGroup"]];

    // 2. Application Data (/var/mobile/Containers/Data/Application)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Dữ liệu ứng dụng"
                                                nameEN:@"Application Data"
                                                  path:@"/private/var/mobile/Containers/Data/Application"
                                              iconName:@"square.grid.2x2.fill"
                                            subtitleVI:@"/var/mobile/Containers/Data/Application"
                                            subtitleEN:@"/var/mobile/Containers/Data/Application"]];

    // 3. Internal Daemons (/var/mobile/Containers/Data/InternalDaemon)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Dịch vụ hệ thống nội bộ"
                                                nameEN:@"Internal Daemons"
                                                  path:@"/private/var/mobile/Containers/Data/InternalDaemon"
                                              iconName:@"cpu.fill"
                                            subtitleVI:@"/var/mobile/Containers/Data/InternalDaemon"
                                            subtitleEN:@"/var/mobile/Containers/Data/InternalDaemon"]];

    // 4. PluginKit Plugins (/var/mobile/Containers/Data/PluginKitPlugin)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Phần mở rộng ứng dụng"
                                                nameEN:@"PluginKit Plugins"
                                                  path:@"/private/var/mobile/Containers/Data/PluginKitPlugin"
                                              iconName:@"puzzlepiece.extension.fill"
                                            subtitleVI:@"/var/mobile/Containers/Data/PluginKitPlugin"
                                            subtitleEN:@"/var/mobile/Containers/Data/PluginKitPlugin"]];

    // 5. System Data (/var/containers/Data/System - TrollStore)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Dữ liệu hệ thống"
                                                nameEN:@"System Data"
                                                  path:@"/private/var/containers/Data/System"
                                              iconName:@"internaldrive.fill"
                                            subtitleVI:@"/var/containers/Data/System (TrollStore)"
                                            subtitleEN:@"/var/containers/Data/System (TrollStore)"]];

    // 6. System Groups (/var/containers/Shared/SystemGroup - TrollStore)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Nhóm cấu hình hệ thống"
                                                nameEN:@"System Groups"
                                                  path:@"/private/var/containers/Shared/SystemGroup"
                                              iconName:@"shield.checkerboard"
                                            subtitleVI:@"/var/containers/Shared/SystemGroup (TrollStore)"
                                            subtitleEN:@"/var/containers/Shared/SystemGroup (TrollStore)"]];

    // 7. User Media (/var/mobile/Media - hotd0g)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Phương tiện người dùng (Media)"
                                                nameEN:@"User Media (hotd0g)"
                                                  path:@"/private/var/mobile/Media"
                                              iconName:@"photo.on.rectangle.angled"
                                            subtitleVI:@"/var/mobile/Media (hotd0g)"
                                            subtitleEN:@"/var/mobile/Media (hotd0g)"]];

    // 8. User Library (/var/mobile/Library - hotd0g)
    [_folders addObject:[ScopedFolder folderWithNameVI:@"Thư viện người dùng (Library)"
                                                nameEN:@"User Library (hotd0g)"
                                                  path:@"/private/var/mobile/Library"
                                              iconName:@"books.vertical.fill"
                                            subtitleVI:@"/var/mobile/Library (hotd0g)"
                                            subtitleEN:@"/var/mobile/Library (hotd0g)"]];
}

- (NSArray<ScopedFolder *> *)allowedFolders {
    return [_folders copy];
}

- (BOOL)isPathAllowed:(NSString *)path {
    if (!path.length) return NO;
    NSString *cleanPath = [path stringByStandardizingPath];
    if (![cleanPath hasPrefix:@"/private"] && [cleanPath hasPrefix:@"/var"]) {
        cleanPath = [@"/private" stringByAppendingString:cleanPath];
    }
    
    // Kiểm tra Thư viện nội bộ của app
    if (_internalDocumentsFolder) {
        NSString *docRoot = [_internalDocumentsFolder.path stringByStandardizingPath];
        if (![docRoot hasPrefix:@"/private"] && [docRoot hasPrefix:@"/var"]) {
            docRoot = [@"/private" stringByAppendingString:docRoot];
        }
        if ([cleanPath isEqualToString:docRoot] || [cleanPath hasPrefix:[docRoot stringByAppendingString:@"/"]]) {
            return YES;
        }
    }
    
    for (ScopedFolder *f in _folders) {
        NSString *root = [f.path stringByStandardizingPath];
        if (![root hasPrefix:@"/private"] && [root hasPrefix:@"/var"]) {
            root = [@"/private" stringByAppendingString:root];
        }
        if ([cleanPath isEqualToString:root] || [cleanPath hasPrefix:[root stringByAppendingString:@"/"]]) {
            return YES;
        }
    }
    return NO;
}

- (void)addCustomFolder:(NSString *)path name:(NSString *)name {
    if (!path.length) return;
    
    NSString *displayName = name.length ? name : [path lastPathComponent];
    ScopedFolder *f = [ScopedFolder folderWithNameVI:displayName
                                              nameEN:displayName
                                                path:path
                                            iconName:@"folder.badge.gearshape"
                                          subtitleVI:path
                                          subtitleEN:path];
    f.isSystemScope = NO;
    [_folders addObject:f];
}

- (void)removeCustomFolderAtIndex:(NSUInteger)index {
    if (index < _folders.count && !_folders[index].isSystemScope) {
        [_folders removeObjectAtIndex:index];
    }
}

static BOOL copy_single_file_stream(NSString *srcPath, NSString *dstPath, NSString **errorText) {
    wq_grant(srcPath);
    wq_grant(dstPath.stringByDeletingLastPathComponent);
    
    int inFd = wq_open_for_reading(srcPath);
    if (inFd < 0) {
        inFd = open(srcPath.fileSystemRepresentation, O_RDONLY);
    }
    if (inFd < 0) {
        if (errorText) *errorText = [NSString stringWithFormat:@"Không thể đọc tệp nguồn: %s", strerror(errno)];
        return NO;
    }
    
    // Đảm bảo thư mục cha tồn tại
    [[NSFileManager defaultManager] createDirectoryAtPath:dstPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    unlink(dstPath.fileSystemRepresentation);
    
    int outFd = open(dstPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (outFd < 0) {
        if (!wq_create_file(dstPath, [NSData data], nil)) {
            close(inFd);
            if (errorText) *errorText = [NSString stringWithFormat:@"Không thể tạo tệp đích: %s", strerror(errno)];
            return NO;
        }
        outFd = open(dstPath.fileSystemRepresentation, O_WRONLY | O_TRUNC);
    }
    
    if (outFd < 0) {
        close(inFd);
        if (errorText) *errorText = [NSString stringWithFormat:@"Không thể mở tệp đích để ghi: %s", strerror(errno)];
        return NO;
    }
    
    const size_t chunkSize = 1024 * 1024; // 1 MB streaming
    uint8_t *buf = (uint8_t *)malloc(chunkSize);
    if (!buf) {
        close(inFd);
        close(outFd);
        if (errorText) *errorText = @"Không đủ bộ nhớ đệm";
        return NO;
    }
    
    BOOL success = YES;
    while (YES) {
        ssize_t n = read(inFd, buf, chunkSize);
        if (n < 0) {
            if (errno == EINTR) continue;
            success = NO;
            if (errorText) *errorText = [NSString stringWithFormat:@"Lỗi khi đọc: %s", strerror(errno)];
            break;
        }
        if (n == 0) break;
        
        ssize_t written = 0;
        while (written < n) {
            ssize_t w = write(outFd, buf + written, (size_t)(n - written));
            if (w < 0) {
                if (errno == EINTR) continue;
                success = NO;
                if (errorText) *errorText = [NSString stringWithFormat:@"Lỗi khi ghi: %s", strerror(errno)];
                break;
            }
            written += w;
        }
        if (!success) break;
    }
    
    free(buf);
    fsync(outFd);
    close(outFd);
    close(inFd);
    
    if (!success) {
        unlink(dstPath.fileSystemRepresentation);
    }
    return success;
}

+ (BOOL)copyItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSString **)errorText {
    if (!srcPath.length || !dstPath.length) {
        if (errorText) *errorText = @"Đường dẫn không hợp lệ";
        return NO;
    }
    
    NSString *cleanSrc = [srcPath stringByStandardizingPath];
    NSString *cleanDst = [dstPath stringByStandardizingPath];
    if ([cleanDst isEqualToString:cleanSrc] || [cleanDst hasPrefix:[cleanSrc stringByAppendingString:@"/"]]) {
        if (errorText) *errorText = @"Không thể sao chép thư mục vào chính nó hoặc thư mục con của nó";
        return NO;
    }
    
    wq_grant(srcPath);
    wq_grant(dstPath.stringByDeletingLastPathComponent);
    
    struct stat st;
    memset(&st, 0, sizeof(st));
    if (lstat(srcPath.fileSystemRepresentation, &st) != 0) {
        if (!wq_stat(srcPath, &st)) {
            if (errorText) *errorText = @"Không tìm thấy tệp hoặc thư mục nguồn";
            return NO;
        }
    }
    
    if (!S_ISDIR(st.st_mode)) {
        return copy_single_file_stream(srcPath, dstPath, errorText);
    }
    
    // Nếu là thư mục
    if (!wq_create_dir(dstPath, nil)) {
        [[NSFileManager defaultManager] createDirectoryAtPath:dstPath withIntermediateDirectories:YES attributes:nil error:nil];
    }
    
    NSArray<NSString *> *children = wq_list(srcPath, nil);
    if (!children) {
        children = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:srcPath error:nil];
    }
    
    for (NSString *sub in children) {
        if ([sub isEqualToString:@"."] || [sub isEqualToString:@".."]) continue;
        NSString *subSrc = [srcPath stringByAppendingPathComponent:sub];
        NSString *subDst = [dstPath stringByAppendingPathComponent:sub];
        if (![self copyItemAtPath:subSrc toPath:subDst error:errorText]) {
            return NO;
        }
    }
    return YES;
}

+ (BOOL)deleteItemRecursive:(NSString *)path error:(NSString **)errorText {
    if (!path.length) return NO;
    
    // 1. Thử xóa trực tiếp bằng NSFileManager (ưu tiên tối cao cho Thư viện nội bộ của app)
    if ([[NSFileManager defaultManager] removeItemAtPath:path error:nil]) {
        return YES;
    }
    
    // 2. Thử xóa trực tiếp POSIX (unlink cho tệp tin / rmdir cho thư mục rỗng)
    if (unlink(path.fileSystemRepresentation) == 0 || rmdir(path.fileSystemRepresentation) == 0) {
        return YES;
    }
    
    // 3. Phân vùng ngoài Sandbox: cấp quyền sandbox extension
    wq_grant(path);
    wq_grant(path.stringByDeletingLastPathComponent);
    
    struct stat st;
    memset(&st, 0, sizeof(st));
    if (lstat(path.fileSystemRepresentation, &st) != 0) {
        if (!wq_stat(path, &st)) {
            return YES; // Đã xóa xong hoặc không tồn tại
        }
    }
    
    if (!S_ISDIR(st.st_mode)) {
        if (unlink(path.fileSystemRepresentation) == 0) return YES;
        return wq_delete(path, errorText);
    }
    
    if (rmdir(path.fileSystemRepresentation) == 0 || wq_delete(path, nil)) {
        return YES;
    }
    
    unsigned long long freed = 0;
    wq_purge_contents(path, &freed);
    
    NSArray<NSString *> *children = wq_list(path, nil);
    if (!children) {
        children = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:nil];
    }
    if (children.count > 0) {
        for (NSString *sub in children) {
            if ([sub isEqualToString:@"."] || [sub isEqualToString:@".."]) continue;
            NSString *subPath = [path stringByAppendingPathComponent:sub];
            [self deleteItemRecursive:subPath error:nil];
        }
    }
    
    if (rmdir(path.fileSystemRepresentation) == 0) return YES;
    if ([[NSFileManager defaultManager] removeItemAtPath:path error:nil]) return YES;
    return wq_delete(path, errorText);
}

+ (BOOL)moveItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSString **)errorText {
    if (!srcPath.length || !dstPath.length) {
        if (errorText) *errorText = @"Đường dẫn không hợp lệ";
        return NO;
    }
    
    wq_grant(srcPath);
    wq_grant(srcPath.stringByDeletingLastPathComponent);
    wq_grant(dstPath);
    wq_grant(dstPath.stringByDeletingLastPathComponent);
    
    // Thử đổi tên / di chuyển nhanh POSIX nếu cùng phân vùng mount point
    if (rename(srcPath.fileSystemRepresentation, dstPath.fileSystemRepresentation) == 0) {
        return YES;
    }
    
    // Nếu khác mount point (EXDEV) hoặc sandbox từ chối rename trực tiếp:
    // Thực hiện fallback Sao chép toàn phần -> Xóa sạch nguồn
    BOOL copyOk = [self copyItemAtPath:srcPath toPath:dstPath error:errorText];
    if (copyOk) {
        [self deleteItemRecursive:srcPath error:nil];
        return YES;
    }
    
    return NO;
}

+ (BOOL)renameItemAtPath:(NSString *)path newName:(NSString *)newName error:(NSString **)errorText {
    if (!path.length || !newName.length) {
        if (errorText) *errorText = LOC(@"Đường dẫn hoặc tên mới không hợp lệ", @"Invalid path or new name");
        return NO;
    }
    
    NSString *cleanName = [newName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!cleanName.length || [cleanName containsString:@"/"] || [cleanName containsString:@"\\"]) {
        if (errorText) *errorText = LOC(@"Tên mới chứa ký tự không hợp lệ", @"New name contains invalid characters");
        return NO;
    }
    
    NSString *parent = [path stringByDeletingLastPathComponent];
    NSString *destPath = [parent stringByAppendingPathComponent:cleanName];
    
    if ([destPath isEqualToString:path]) {
        return YES;
    }
    
    if ([[NSFileManager defaultManager] fileExistsAtPath:destPath]) {
        if (errorText) *errorText = [NSString stringWithFormat:LOC(@"Tệp hoặc thư mục '%@' đã tồn tại", @"Item '%@' already exists"), cleanName];
        return NO;
    }
    
    return [self moveItemAtPath:path toPath:destPath error:errorText];
}

#pragma mark - Zip Compression & Extraction Methods

+ (BOOL)unzipFileAtPath:(NSString *)zipPath toDirectory:(NSString *)destDir error:(NSString **)errorText {
    if (!zipPath.length || !destDir.length) {
        if (errorText) *errorText = LOC(@"Đường dẫn không hợp lệ", @"Invalid path");
        return NO;
    }
    
    wq_grant(zipPath);
    wq_grant(destDir);
    
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:nil];
    
    return unzip_with_zlib(zipPath, destDir, errorText);
}

+ (BOOL)zipItemAtPath:(NSString *)sourcePath toZipPath:(NSString *)zipPath error:(NSString **)errorText {
    if (!sourcePath.length || !zipPath.length) {
        if (errorText) *errorText = LOC(@"Đường dẫn không hợp lệ", @"Invalid path");
        return NO;
    }
    
    wq_grant(sourcePath);
    wq_grant(zipPath.stringByDeletingLastPathComponent);
    
    [[NSFileManager defaultManager] createDirectoryAtPath:zipPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    
    return zip_with_zlib(sourcePath, zipPath, errorText);
}

+ (NSUInteger)importItemsAtURLs:(NSArray<NSURL *> *)urls toDirectory:(NSString *)destDir errors:(NSMutableArray<NSString *> *)errors {
    if (urls.count == 0 || !destDir.length) return 0;
    
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:nil];
    wq_grant(destDir);
    
    NSUInteger success = 0;
    for (NSURL *url in urls) {
        BOOL accessing = [url startAccessingSecurityScopedResource];
        NSString *fileName = [url lastPathComponent];
        if (!fileName.length) fileName = @"ImportedItem";
        
        NSString *destPath = [destDir stringByAppendingPathComponent:fileName];
        
        // Tránh trùng lặp tên tệp: tự động sinh filename (1).ext
        if ([fm fileExistsAtPath:destPath]) {
            NSString *baseName = [fileName stringByDeletingPathExtension];
            NSString *ext = [fileName pathExtension];
            NSInteger count = 1;
            while ([fm fileExistsAtPath:destPath]) {
                NSString *newName = (ext.length > 0)
                    ? [NSString stringWithFormat:@"%@ (%ld).%@", baseName, (long)count, ext]
                    : [NSString stringWithFormat:@"%@ (%ld)", baseName, (long)count];
                destPath = [destDir stringByAppendingPathComponent:newName];
                count++;
            }
        }
        
        NSError *err = nil;
        BOOL ok = [fm copyItemAtPath:url.path toPath:destPath error:&err];
        if (!ok || ![fm fileExistsAtPath:destPath]) {
            NSData *data = [NSData dataWithContentsOfURL:url];
            if (data.length > 0) {
                ok = [data writeToFile:destPath atomically:YES];
            }
        }
        if (!ok) {
            ok = [self copyItemAtPath:url.path toPath:destPath error:&err];
        }
        
        if (accessing) {
            [url stopAccessingSecurityScopedResource];
        }
        
        if (ok) {
            success++;
        } else {
            if (errors) {
                [errors addObject:[NSString stringWithFormat:@"%@: %@", fileName, err.localizedDescription ?: LOC(@"Lỗi sao chép", @"Copy error")]];
            }
        }
    }
    return success;
}

@end
