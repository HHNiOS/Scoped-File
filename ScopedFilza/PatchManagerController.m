//
//  PatchManagerController.m
//  ScopedFilza
//

#import "PatchManagerController.h"
#import "ScopeManager.h"
#import "Localization.h"
#import "PreloadManager.h"
#import "WQAccess.h"
#import "WQLaunchServices.h"
#import "FileBrowserController.h"
#import <sys/stat.h>
#import <dlfcn.h>
#import <spawn.h>
#import <sys/wait.h>

#pragma mark - Zip Extraction Helper

static BOOL extract_zip_to_dir(NSString *zipPath, NSString *destDir, NSString **errorText) {
    return [ScopeManager unzipFileAtPath:zipPath toDirectory:destDir error:errorText];
}

#pragma mark - Content & App Resolution Helpers

static NSString *clean_zip_name(NSString *rawPathOrName) {
    if (!rawPathOrName.length) return @"";
    NSString *name = [rawPathOrName lastPathComponent];
    // Chỉ loại bỏ phần mở rộng nếu đúng là đuôi zip
    if ([name.pathExtension.lowercaseString isEqualToString:@"zip"]) {
        name = [name substringToIndex:name.length - (name.pathExtension.length + 1)];
    }
    // Nếu có tiền tố UUID_ (ví dụ: <UUID>_com.garena.game.kgvn), loại bỏ tiền tố UUID_
    if ([name containsString:@"_"]) {
        NSRange r = [name rangeOfString:@"_"];
        NSString *prefix = [name substringToIndex:r.location];
        if (prefix.length >= 32) {
            name = [name substringFromIndex:r.location + 1];
        }
    }
    return name;
}

static NSArray<SFFileItem *> *get_installed_application_containers(void) {
    NSString *appDataPath = @"/private/var/mobile/Containers/Data/Application";
    NSArray<SFFileItem *> *cached = [[PreloadManager sharedManager] cachedItemsForPath:appDataPath];
    if (!cached.count) {
        cached = [[PreloadManager sharedManager] cachedItemsForPath:@"/var/mobile/Containers/Data/Application"];
    }
    if (cached.count > 0) return cached;
    
    NSMutableDictionary<NSString *, SFFileItem *> *uniqueApps = [NSMutableDictionary dictionary];
    
    // Ưu tiên quét qua LaunchServices database (nhanh nhất và không bị giới hạn permission)
    NSArray<NSString *> *lsContainers = wq_ls_container_paths(nil);
    if (lsContainers.count > 0) {
        for (NSString *full in lsContainers) {
            if (![full containsString:@"/Containers/Data/Application/"]) continue;
            NSString *label = wq_bundle_id_for_container(full) ?: wq_container_label(full);
            if (!label.length) continue;
            
            NSString *name = [full lastPathComponent];
            NSString *disp = wq_display_name(label);
            
            SFFileItem *item = [[SFFileItem alloc] init];
            item.name = (disp.length > 0) ? disp : label;
            item.appName = item.name;
            item.bundleID = label;
            item.uuid = name;
            item.fullPath = full;
            item.isDirectory = YES;
            item.containerLabel = label;
            
            NSString *dedupKey = label.lowercaseString;
            if (!uniqueApps[dedupKey]) {
                uniqueApps[dedupKey] = item;
            }
        }
    }
    
    // Quét trực tiếp thư mục fallback
    if (uniqueApps.count == 0) {
        wq_grant(appDataPath);
        NSArray<NSString *> *dirs = wq_list(appDataPath, nil);
        for (NSString *dirName in dirs) {
            if ([dirName isEqualToString:@"."] || [dirName isEqualToString:@".."]) continue;
            NSString *full = [appDataPath stringByAppendingPathComponent:dirName];
            NSString *label = wq_container_label(full) ?: wq_bundle_id_for_container(full);
            NSString *disp = wq_display_name(label);
            
            SFFileItem *item = [[SFFileItem alloc] init];
            item.name = (disp.length > 0) ? disp : (label.length ? label : dirName);
            item.appName = item.name;
            item.bundleID = label ?: @"";
            item.uuid = dirName;
            item.fullPath = full;
            item.isDirectory = YES;
            item.containerLabel = label ?: dirName;
            
            NSString *dedupKey = label.length ? label.lowercaseString : dirName;
            if (!uniqueApps[dedupKey]) {
                uniqueApps[dedupKey] = item;
            }
        }
    }
    
    NSMutableArray<SFFileItem *> *result = [NSMutableArray arrayWithArray:uniqueApps.allValues];
    [result sortUsingComparator:^NSComparisonResult(SFFileItem *obj1, SFFileItem *obj2) {
        return [obj1.appName localizedStandardCompare:obj2.appName];
    }];
    return [result copy];
}

static SFFileItem *find_installed_app_by_bundle_id(NSString *targetBundleID) {
    if (!targetBundleID.length) return nil;
    NSString *cleanTarget = [targetBundleID stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    
    // 1. Kiểm tra cache trong PreloadManager
    NSArray<NSString *> *searchRoots = @[
        @"/private/var/mobile/Containers/Data/Application",
        @"/var/mobile/Containers/Data/Application"
    ];
    for (NSString *root in searchRoots) {
        NSArray<SFFileItem *> *cached = [[PreloadManager sharedManager] cachedItemsForPath:root];
        for (SFFileItem *app in cached) {
            if ([app.bundleID.lowercaseString isEqualToString:cleanTarget] ||
                [app.containerLabel.lowercaseString isEqualToString:cleanTarget] ||
                [app.uuid.lowercaseString isEqualToString:cleanTarget]) {
                return app;
            }
        }
    }
    
    // 2. Tra cứu qua get_installed_application_containers()
    NSArray<SFFileItem *> *installed = get_installed_application_containers();
    for (SFFileItem *app in installed) {
        if ([app.bundleID.lowercaseString isEqualToString:cleanTarget] ||
            [app.containerLabel.lowercaseString isEqualToString:cleanTarget] ||
            [app.uuid.lowercaseString isEqualToString:cleanTarget]) {
            return app;
        }
    }
    
    // 3. Tra cứu trực tiếp qua LaunchServices API wq_ls_container_paths
    NSArray<NSString *> *lsContainers = wq_ls_container_paths(nil);
    if (lsContainers.count > 0) {
        for (NSString *full in lsContainers) {
            if (![full containsString:@"/Containers/Data/Application/"]) continue;
            NSString *label = wq_bundle_id_for_container(full) ?: wq_container_label(full);
            NSString *name = [full lastPathComponent];
            if ((label.length && [label.lowercaseString isEqualToString:cleanTarget]) ||
                [name.lowercaseString isEqualToString:cleanTarget]) {
                NSString *disp = wq_display_name(label);
                SFFileItem *item = [[SFFileItem alloc] init];
                item.name = (disp.length > 0) ? disp : (label.length ? label : name);
                item.appName = item.name;
                item.bundleID = label ?: @"";
                item.uuid = name;
                item.fullPath = full;
                item.isDirectory = YES;
                item.containerLabel = label ?: name;
                return item;
            }
        }
    }
    
    // 4. Quét trực tiếp thư mục /private/var/mobile/Containers/Data/Application và /var/mobile/Containers/Data/Application
    for (NSString *appDataRoot in searchRoots) {
        wq_grant(appDataRoot);
        NSArray<NSString *> *dirs = wq_list(appDataRoot, nil);
        if (!dirs) {
            dirs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:appDataRoot error:nil];
        }
        for (NSString *dirName in dirs) {
            if ([dirName isEqualToString:@"."] || [dirName isEqualToString:@".."]) continue;
            NSString *full = [appDataRoot stringByAppendingPathComponent:dirName];
            NSString *label = wq_container_label(full) ?: wq_bundle_id_for_container(full);
            if ((label.length && [label.lowercaseString isEqualToString:cleanTarget]) ||
                [dirName.lowercaseString isEqualToString:cleanTarget]) {
                NSString *disp = wq_display_name(label);
                SFFileItem *item = [[SFFileItem alloc] init];
                item.name = (disp.length > 0) ? disp : (label.length ? label : dirName);
                item.appName = item.name;
                item.bundleID = label ?: @"";
                item.uuid = dirName;
                item.fullPath = full;
                item.isDirectory = YES;
                item.containerLabel = label ?: dirName;
                return item;
            }
        }
    }
    
    return nil;
}

static BOOL detect_patch_info(NSString *stagingDir, NSString *rawZipName, NSString **outBundleID, NSString **outContentRoot) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *cleanZipName = clean_zip_name(rawZipName);
    
    NSString *detectedBundle = nil;
    NSString *contentRoot = nil;
    
    NSArray *items = [fm contentsOfDirectoryAtPath:stagingDir error:nil];
    NSMutableArray<NSString *> *validItems = [NSMutableArray array];
    for (NSString *item in items) {
        if ([item isEqualToString:@"__MACOSX"] || [item hasPrefix:@"."]) continue;
        [validItems addObject:item];
    }
    
    // Kiểm tra xem tên file ZIP có khớp với app cài đặt trên máy không
    SFFileItem *appFromZip = find_installed_app_by_bundle_id(cleanZipName);
    
    // 1. Quét các thư mục con trong stagingDir
    for (NSString *item in validItems) {
        NSString *itemPath = [stagingDir stringByAppendingPathComponent:item];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:itemPath isDirectory:&isDir] && isDir) {
            // Kiểm tra xem tên thư mục có khớp với Bundle ID app trên máy không
            SFFileItem *appFromDir = find_installed_app_by_bundle_id(item);
            if (appFromDir) {
                detectedBundle = appFromDir.bundleID ?: item;
                contentRoot = itemPath;
                break;
            }
            if ([item containsString:@"."] && ![item hasPrefix:@"_"]) {
                detectedBundle = item;
                contentRoot = itemPath;
                break;
            }
        }
    }
    
    // 2. Nếu trong stagingDir chứa trực tiếp Documents hoặc Document hoặc Library
    if (!detectedBundle) {
        for (NSString *item in validItems) {
            NSString *lower = item.lowercaseString;
            if ([lower isEqualToString:@"documents"] || [lower isEqualToString:@"document"] || [lower isEqualToString:@"library"]) {
                contentRoot = stagingDir;
                if (appFromZip) {
                    detectedBundle = appFromZip.bundleID ?: cleanZipName;
                } else if ([cleanZipName containsString:@"."]) {
                    detectedBundle = cleanZipName;
                }
                break;
            }
        }
    }
    
    // 3. Nếu có 1 thư mục bao bọc ngoài cùng (wrapper folder)
    if (!detectedBundle && validItems.count == 1) {
        NSString *single = validItems.firstObject;
        NSString *singlePath = [stagingDir stringByAppendingPathComponent:single];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:singlePath isDirectory:&isDir] && isDir) {
            NSArray *subItems = [fm contentsOfDirectoryAtPath:singlePath error:nil];
            for (NSString *sub in subItems) {
                if ([sub isEqualToString:@"__MACOSX"] || [sub hasPrefix:@"."]) continue;
                NSString *subPath = [singlePath stringByAppendingPathComponent:sub];
                BOOL subIsDir = NO;
                if ([fm fileExistsAtPath:subPath isDirectory:&subIsDir] && subIsDir) {
                    SFFileItem *appFromSub = find_installed_app_by_bundle_id(sub);
                    if (appFromSub) {
                        detectedBundle = appFromSub.bundleID ?: sub;
                        contentRoot = subPath;
                        break;
                    }
                    if ([sub containsString:@"."] && ![sub hasPrefix:@"_"]) {
                        detectedBundle = sub;
                        contentRoot = subPath;
                        break;
                    }
                    NSString *subLow = sub.lowercaseString;
                    if ([subLow isEqualToString:@"documents"] || [subLow isEqualToString:@"document"] || [subLow isEqualToString:@"library"]) {
                        contentRoot = singlePath;
                        if (appFromZip) {
                            detectedBundle = appFromZip.bundleID ?: cleanZipName;
                        } else if ([cleanZipName containsString:@"."]) {
                            detectedBundle = cleanZipName;
                        }
                        break;
                    }
                }
            }
        }
    }
    
    // 4. Fallback: Nếu vẫn chưa có Bundle ID, lấy từ tên file ZIP
    if (!detectedBundle.length) {
        if (appFromZip) {
            detectedBundle = appFromZip.bundleID ?: cleanZipName;
        } else if ([cleanZipName containsString:@"."] && ![cleanZipName hasPrefix:@"Probe_"] && ![cleanZipName hasPrefix:@"Apply_"]) {
            detectedBundle = cleanZipName;
        }
    }
    
    if (!contentRoot) {
        contentRoot = stagingDir;
    }
    
    if (outBundleID) *outBundleID = detectedBundle;
    if (outContentRoot) *outContentRoot = contentRoot;
    return YES;
}

#pragma mark - SFPatchItem Implementation

@implementation SFPatchItem

- (instancetype)init {
    self = [super init];
    if (self) {
        _patchID = [[NSUUID UUID] UUIDString];
        _name = @"Patch Package";
        _zipFileName = @"";
        _zipFilePath = @"";
        _targetAppName = @"";
        _targetBundleID = @"";
        _targetUUID = @"";
        _targetContainerPath = @"";
        _relativeFilePaths = [NSMutableArray array];
        _backedUpRelativePaths = [NSMutableArray array];
        _newlyCreatedRelativePaths = [NSMutableArray array];
        _isApplied = NO;
        _note = @"";
        _dateModified = [NSDate date];
        _totalSize = 0;
    }
    return self;
}

- (NSDictionary *)toDictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"patchID"] = self.patchID ?: @"";
    d[@"name"] = self.name ?: @"";
    d[@"zipFileName"] = self.zipFileName ?: @"";
    d[@"zipFilePath"] = self.zipFilePath ?: @"";
    d[@"targetAppName"] = self.targetAppName ?: @"";
    d[@"targetBundleID"] = self.targetBundleID ?: @"";
    d[@"targetUUID"] = self.targetUUID ?: @"";
    d[@"targetContainerPath"] = self.targetContainerPath ?: @"";
    d[@"relativeFilePaths"] = self.relativeFilePaths ?: @[];
    d[@"backedUpRelativePaths"] = self.backedUpRelativePaths ?: @[];
    d[@"newlyCreatedRelativePaths"] = self.newlyCreatedRelativePaths ?: @[];
    d[@"isApplied"] = @(self.isApplied);
    d[@"note"] = self.note ?: @"";
    d[@"dateModified"] = @([self.dateModified timeIntervalSince1970]);
    d[@"totalSize"] = @(self.totalSize);
    return [d copy];
}

+ (instancetype)fromDictionary:(NSDictionary *)dict {
    SFPatchItem *p = [[SFPatchItem alloc] init];
    p.patchID = dict[@"patchID"] ?: [[NSUUID UUID] UUIDString];
    p.name = dict[@"name"] ?: @"Patch";
    p.zipFileName = dict[@"zipFileName"] ?: @"";
    p.zipFilePath = dict[@"zipFilePath"] ?: @"";
    p.targetAppName = dict[@"targetAppName"] ?: @"";
    p.targetBundleID = dict[@"targetBundleID"] ?: @"";
    p.targetUUID = dict[@"targetUUID"] ?: @"";
    p.targetContainerPath = dict[@"targetContainerPath"] ?: @"";
    p.relativeFilePaths = [NSMutableArray arrayWithArray:dict[@"relativeFilePaths"] ?: @[]];
    p.backedUpRelativePaths = [NSMutableArray arrayWithArray:dict[@"backedUpRelativePaths"] ?: @[]];
    p.newlyCreatedRelativePaths = [NSMutableArray arrayWithArray:dict[@"newlyCreatedRelativePaths"] ?: @[]];
    p.isApplied = [dict[@"isApplied"] boolValue];
    p.note = dict[@"note"] ?: @"";
    p.totalSize = [dict[@"totalSize"] unsignedLongLongValue];
    if (dict[@"dateModified"]) {
        p.dateModified = [NSDate dateWithTimeIntervalSince1970:[dict[@"dateModified"] doubleValue]];
    }
    return p;
}

@end

#pragma mark - SFPatchManager Implementation

@interface SFPatchManager ()
@property (nonatomic, strong) NSMutableArray<SFPatchItem *> *mutablePatches;
@end

@implementation SFPatchManager

+ (instancetype)sharedManager {
    static SFPatchManager *s_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_instance = [[SFPatchManager alloc] init];
    });
    return s_instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _mutablePatches = [NSMutableArray array];
        [self loadPatches];
    }
    return self;
}

- (NSArray<SFPatchItem *> *)patches {
    return [_mutablePatches copy];
}

- (NSString *)patchesStoreDirectory {
    NSString *docs = [ScopeManager appDocumentsPath];
    NSString *dir = [docs stringByAppendingPathComponent:@"Patches"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSString *)patchesFilePath {
    return [[self patchesStoreDirectory] stringByAppendingPathComponent:@"patches_manifest.json"];
}

- (NSString *)backupRootForPatch:(SFPatchItem *)patch {
    NSString *docs = [ScopeManager appDocumentsPath];
    NSString *dir = [docs stringByAppendingPathComponent:[NSString stringWithFormat:@"PatchBackups/%@", patch.patchID]];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (void)savePatches {
    NSMutableArray *arr = [NSMutableArray array];
    for (SFPatchItem *p in _mutablePatches) {
        [arr addObject:[p toDictionary]];
    }
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:arr options:NSJSONWritingPrettyPrinted error:&err];
    if (data) {
        [data writeToFile:[self patchesFilePath] atomically:YES];
    }
}

- (void)loadPatches {
    [_mutablePatches removeAllObjects];
    NSString *file = [self patchesFilePath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:file]) return;
    
    NSData *data = [NSData dataWithContentsOfFile:file];
    if (!data) return;
    
    NSError *err = nil;
    NSArray *arr = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if ([arr isKindOfClass:[NSArray class]]) {
        for (NSDictionary *d in arr) {
            if ([d isKindOfClass:[NSDictionary class]]) {
                [_mutablePatches addObject:[SFPatchItem fromDictionary:d]];
            }
        }
    }
}

- (void)addPatch:(SFPatchItem *)patch {
    if (!patch) return;
    [_mutablePatches insertObject:patch atIndex:0];
    [self savePatches];
}

- (void)removePatchAtIndex:(NSUInteger)index {
    if (index < _mutablePatches.count) {
        SFPatchItem *p = _mutablePatches[index];
        // Xóa file ZIP lưu trữ
        if (p.zipFilePath.length) {
            [[NSFileManager defaultManager] removeItemAtPath:p.zipFilePath error:nil];
        }
        // Xóa thư mục Backup
        NSString *backupDir = [self backupRootForPatch:p];
        [ScopeManager deleteItemRecursive:backupDir error:nil];
        
        [_mutablePatches removeObjectAtIndex:index];
        [self savePatches];
    }
}

#pragma mark - Apply & Revert Logic

static void recursively_collect_files(NSString *baseDir, NSString *currentSubdir, NSMutableArray<NSString *> *outList) {
    NSString *dirPath = currentSubdir.length ? [baseDir stringByAppendingPathComponent:currentSubdir] : baseDir;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:dirPath error:nil];
    for (NSString *item in items) {
        if ([item isEqualToString:@"__MACOSX"] || [item hasPrefix:@"."]) continue;
        NSString *rel = currentSubdir.length ? [currentSubdir stringByAppendingPathComponent:item] : item;
        NSString *full = [baseDir stringByAppendingPathComponent:rel];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&isDir] && isDir) {
            recursively_collect_files(baseDir, rel, outList);
        } else {
            [outList addObject:rel];
        }
    }
}

- (BOOL)applyPatch:(SFPatchItem *)patch error:(NSString **)errorText {
    if (!patch.zipFilePath.length || ![[NSFileManager defaultManager] fileExistsAtPath:patch.zipFilePath]) {
        if (errorText) *errorText = LOC(@"Tệp ZIP của gói patch không tồn tại", @"Patch ZIP file does not exist");
        return NO;
    }
    
    // Tự động kiểm tra và định vị container ứng dụng đích
    if (!patch.targetContainerPath.length || ![[NSFileManager defaultManager] fileExistsAtPath:patch.targetContainerPath]) {
        if (patch.targetBundleID.length) {
            SFFileItem *refound = find_installed_app_by_bundle_id(patch.targetBundleID);
            if (refound && refound.fullPath.length) {
                patch.targetAppName = refound.appName ?: refound.name;
                patch.targetContainerPath = refound.fullPath;
                patch.targetUUID = refound.uuid;
                [self savePatches];
            }
        }
    }
    
    if (!patch.targetContainerPath.length || ![[NSFileManager defaultManager] fileExistsAtPath:patch.targetContainerPath]) {
        if (errorText) *errorText = [NSString stringWithFormat:LOC(@"Không tìm thấy ứng dụng đích (%@) trên thiết bị", @"Target app (%@) container not found on device"), patch.targetBundleID ?: patch.targetAppName];
        return NO;
    }
    
    wq_grant(patch.targetContainerPath);
    
    // 1. Giải nén vào thư mục tạm thời
    NSString *stagingDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"Apply_%@", patch.patchID]];
    [[NSFileManager defaultManager] removeItemAtPath:stagingDir error:nil];
    
    NSString *unzipErr = nil;
    if (!extract_zip_to_dir(patch.zipFilePath, stagingDir, &unzipErr)) {
        if (errorText) *errorText = unzipErr ?: LOC(@"Giải nén tệp ZIP thất bại", @"Failed to extract ZIP");
        return NO;
    }
    
    // 2. Tìm thư mục nội dung (content root)
    NSString *contentRoot = nil;
    detect_patch_info(stagingDir, patch.zipFileName, nil, &contentRoot);
    
    // 3. Quét toàn bộ tệp bên trong contentRoot
    NSMutableArray<NSString *> *allFiles = [NSMutableArray array];
    recursively_collect_files(contentRoot, @"", allFiles);
    
    if (allFiles.count == 0) {
        [[NSFileManager defaultManager] removeItemAtPath:stagingDir error:nil];
        if (errorText) *errorText = LOC(@"Gói ZIP không chứa tệp tin nào để áp dụng", @"ZIP package contains no files to apply");
        return NO;
    }
    
    // Chuẩn bị thư mục Backup
    NSString *backupRoot = [self backupRootForPatch:patch];
    [patch.relativeFilePaths removeAllObjects];
    [patch.backedUpRelativePaths removeAllObjects];
    [patch.newlyCreatedRelativePaths removeAllObjects];
    
    NSFileManager *fm = [NSFileManager defaultManager];
    
    // 4. Áp dụng từng tệp tin và sao lưu tệp gốc
    for (NSString *relPath in allFiles) {
        NSString *srcFile = [contentRoot stringByAppendingPathComponent:relPath];
        
        // Chuẩn hóa tên thư mục đích:
        // - Nếu là "Document/..." -> chuyển thành "Documents/..."
        // - Nếu tệp lẻ hoặc thư mục con không có tiền tố Documents/ hoặc Library/ -> tự động đưa vào Documents/...
        NSString *mappedRelPath = relPath;
        if ([relPath hasPrefix:@"Document/"]) {
            mappedRelPath = [@"Documents" stringByAppendingString:[relPath substringFromIndex:@"Document".length]];
        } else if (![relPath hasPrefix:@"Documents/"] && ![relPath hasPrefix:@"Library/"]) {
            mappedRelPath = [@"Documents" stringByAppendingPathComponent:relPath];
        }
        
        NSString *dstFile = [patch.targetContainerPath stringByAppendingPathComponent:mappedRelPath];
        NSString *backupFile = [backupRoot stringByAppendingPathComponent:mappedRelPath];
        
        // Nếu tệp đích đã tồn tại -> sao lưu bản gốc
        if ([fm fileExistsAtPath:dstFile]) {
            [ScopeManager copyItemAtPath:dstFile toPath:backupFile error:nil];
            [patch.backedUpRelativePaths addObject:mappedRelPath];
        } else {
            // Tệp mới toanh do patch thêm vào
            [patch.newlyCreatedRelativePaths addObject:mappedRelPath];
        }
        
        // Ghi đè tệp vá vào ứng dụng
        NSString *copyErr = nil;
        if (![ScopeManager copyItemAtPath:srcFile toPath:dstFile error:&copyErr]) {
            [[NSFileManager defaultManager] removeItemAtPath:stagingDir error:nil];
            if (errorText) *errorText = [NSString stringWithFormat:@"%@: %@", [mappedRelPath lastPathComponent], copyErr];
            return NO;
        }
        [patch.relativeFilePaths addObject:mappedRelPath];
    }
    
    // Dọn dẹp thư mục tạm
    [[NSFileManager defaultManager] removeItemAtPath:stagingDir error:nil];
    
    patch.isApplied = YES;
    patch.dateModified = [NSDate date];
    [self savePatches];
    return YES;
}

- (BOOL)revertPatch:(SFPatchItem *)patch error:(NSString **)errorText {
    // Tự động kiểm tra và định vị container ứng dụng đích nếu UUID thay đổi
    if (!patch.targetContainerPath.length || ![[NSFileManager defaultManager] fileExistsAtPath:patch.targetContainerPath]) {
        if (patch.targetBundleID.length) {
            SFFileItem *refound = find_installed_app_by_bundle_id(patch.targetBundleID);
            if (refound && refound.fullPath.length) {
                patch.targetAppName = refound.appName ?: refound.name;
                patch.targetContainerPath = refound.fullPath;
                patch.targetUUID = refound.uuid;
                [self savePatches];
            }
        }
    }
    
    if (!patch.targetContainerPath.length || ![[NSFileManager defaultManager] fileExistsAtPath:patch.targetContainerPath]) {
        if (errorText) *errorText = LOC(@"Đường dẫn ứng dụng đích không hợp lệ hoặc không tồn tại", @"Invalid target container path");
        return NO;
    }
    
    wq_grant(patch.targetContainerPath);
    NSString *backupRoot = [self backupRootForPatch:patch];
    
    // 1. Khôi phục các tệp gốc đã được sao lưu
    for (NSString *relPath in patch.backedUpRelativePaths) {
        NSString *backupFile = [backupRoot stringByAppendingPathComponent:relPath];
        NSString *dstFile = [patch.targetContainerPath stringByAppendingPathComponent:relPath];
        if ([[NSFileManager defaultManager] fileExistsAtPath:backupFile]) {
            [ScopeManager copyItemAtPath:backupFile toPath:dstFile error:nil];
        }
    }
    
    // 2. Xóa các tệp mới do patch sinh ra (không có trong bản gốc)
    for (NSString *relPath in patch.newlyCreatedRelativePaths) {
        NSString *dstFile = [patch.targetContainerPath stringByAppendingPathComponent:relPath];
        [ScopeManager deleteItemRecursive:dstFile error:nil];
    }
    
    // 3. Xóa thư mục backup
    [ScopeManager deleteItemRecursive:backupRoot error:nil];
    [patch.backedUpRelativePaths removeAllObjects];
    [patch.newlyCreatedRelativePaths removeAllObjects];
    
    patch.isApplied = NO;
    patch.dateModified = [NSDate date];
    [self savePatches];
    return YES;
}

- (BOOL)applyAllPatchesWithError:(NSString **)errorText {
    BOOL allOk = YES;
    for (SFPatchItem *p in _mutablePatches) {
        if (!p.isApplied) {
            NSString *err = nil;
            if (![self applyPatch:p error:&err]) {
                allOk = NO;
                if (errorText && !*errorText) *errorText = [NSString stringWithFormat:@"%@: %@", p.name, err];
            }
        }
    }
    return allOk;
}

- (BOOL)revertAllPatchesWithError:(NSString **)errorText {
    BOOL allOk = YES;
    for (SFPatchItem *p in _mutablePatches) {
        if (p.isApplied) {
            NSString *err = nil;
            if (![self revertPatch:p error:&err]) {
                allOk = NO;
                if (errorText && !*errorText) *errorText = [NSString stringWithFormat:@"%@: %@", p.name, err];
            }
        }
    }
    return allOk;
}

@end

#pragma mark - Target App Selection Modal (Fast & Crash-Free for 1000+ Apps)

@interface TargetAppPickerController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) void (^onAppSelected)(SFFileItem *app);
@property (nonatomic, strong) NSArray<SFFileItem *> *allApps;
@property (nonatomic, strong) NSArray<SFFileItem *> *filteredApps;
@property (nonatomic, strong) UISearchController *searchController;
@end

@implementation TargetAppPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.title = LOC(@"Chọn Ứng Dụng Đích", @"Select Target App");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(onCancel)];
    
    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = LOC(@"Tìm theo tên hoặc Bundle ID...", @"Search name or Bundle ID...");
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;
    
    self.tableView.rowHeight = 62.0;
    self.filteredApps = self.allApps;
}

- (void)onCancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = searchController.searchBar.text;
    if (q.length > 0) {
        NSPredicate *pred = [NSPredicate predicateWithFormat:@"appName CONTAINS[cd] %@ OR name CONTAINS[cd] %@ OR bundleID CONTAINS[cd] %@", q, q, q];
        self.filteredApps = [self.allApps filteredArrayUsingPredicate:pred];
    } else {
        self.filteredApps = self.allApps;
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *CellId = @"TargetAppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:CellId];
        cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    SFFileItem *app = self.filteredApps[indexPath.row];
    cell.textLabel.text = app.appName.length ? app.appName : app.name;
    cell.detailTextLabel.text = app.bundleID.length ? app.bundleID : app.uuid;
    
    UIImage *icon = [[AppIconManager sharedManager] iconForBundleID:app.bundleID bundlePath:nil];
    if (!icon) {
        icon = [AppIconManager monogramIconForName:cell.textLabel.text bundleID:app.bundleID size:CGSizeMake(38, 38)];
    }
    cell.imageView.image = icon;
    cell.imageView.layer.cornerRadius = 8.0;
    cell.imageView.layer.masksToBounds = YES;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    SFFileItem *app = self.filteredApps[indexPath.row];
    if (self.onAppSelected) self.onAppSelected(app);
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - PatchManagerController Implementation

@interface PatchManagerController ()
@end

@implementation PatchManagerController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    
    self.navigationItem.title = LOC(@"Quản lý Patch", @"Patch Manager");
    self.tabBarItem.title = LOC(@"Patch", @"Patch");
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 74.0;
    
    // Nút thêm Patch mới (+)
    UIBarButtonItem *addBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                            target:self
                                                                            action:@selector(onAddPatchTapped)];
    self.navigationItem.rightBarButtonItem = addBtn;
    
    // Refresh control
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(handleRefresh) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)handleRefresh {
    [[SFPatchManager sharedManager] loadPatches];
    [self.tableView reloadData];
    [self.refreshControl endRefreshing];
}

#pragma mark - Table View Data Source & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return LOC(@"TỔNG QUAN HỆ THỐNG PATCH", @"PATCH SYSTEM OVERVIEW");
    return LOC(@"GÓI PATCH ĐÃ CÀI ĐẶT", @"INSTALLED PATCH PACKAGES");
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return LOC(@"Gạt công tắc để Áp dụng hoặc Gỡ bỏ patch. Chạm vào mục để xem chi tiết tệp tin hoặc đổi ứng dụng đích.",
                   @"Toggle switch to apply or revert patch. Tap a row to inspect files or reassign target app.");
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return 2;
    }
    NSInteger count = [SFPatchManager sharedManager].patches.count;
    return count > 0 ? count : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    // ---- Section 0: Overview ----
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            static NSString *CellId = @"PatchOverviewCell";
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellId];
            if (!cell) {
                cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:CellId];
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
            NSInteger total = [SFPatchManager sharedManager].patches.count;
            NSInteger applied = 0;
            for (SFPatchItem *p in [SFPatchManager sharedManager].patches) {
                if (p.isApplied) applied++;
            }
            cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
            cell.textLabel.text = LOC(@"Trình Quản lý Patch File (.zip)", @"File Patch Manager (.zip)");
            cell.detailTextLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            cell.detailTextLabel.text = [NSString stringWithFormat:LOC(@"Đang kích hoạt: %ld / %ld gói patch", @"Active: %ld / %ld packages"), (long)applied, (long)total];
            cell.imageView.image = [UIImage systemImageNamed:@"shippingbox.fill"];
            cell.imageView.tintColor = (applied > 0) ? [UIColor systemGreenColor] : [UIColor systemBlueColor];
            return cell;
        } else {
            static NSString *BatchCellId = @"PatchBatchActionsCell";
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:BatchCellId];
            if (!cell) {
                cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:BatchCellId];
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            }
            cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
            cell.textLabel.text = LOC(@"Thao tác hàng loạt", @"Batch Operations");
            cell.detailTextLabel.text = LOC(@"Áp dụng / Khôi phục tất cả", @"Apply / Revert All");
            cell.imageView.image = [UIImage systemImageNamed:@"slider.horizontal.3"];
            cell.imageView.tintColor = [UIColor systemIndigoColor];
            return cell;
        }
    }
    
    // ---- Section 1: Patch List ----
    NSArray<SFPatchItem *> *list = [SFPatchManager sharedManager].patches;
    if (list.count == 0) {
        static NSString *EmptyId = @"PatchEmptyCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:EmptyId];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:EmptyId];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        cell.textLabel.text = LOC(@"Chưa có Gói Patch nào", @"No Patch Packages");
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        cell.detailTextLabel.text = LOC(@"Chạm '+' để thêm file ZIP (<bundleID>/Documents/...) từ máy hoặc Thư viện nội bộ.",
                                        @"Tap '+' to add a ZIP package (<bundleID>/Documents/...) from Files or App Documents.");
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.numberOfLines = 2;
        cell.imageView.image = [UIImage systemImageNamed:@"shippingbox"];
        cell.imageView.tintColor = [UIColor secondaryLabelColor];
        cell.accessoryView = nil;
        return cell;
    }
    
    static NSString *ItemCellId = @"PatchItemCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ItemCellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:ItemCellId];
        cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        cell.detailTextLabel.numberOfLines = 2;
    }
    
    SFPatchItem *patch = list[indexPath.row];
    cell.textLabel.text = patch.name;
    
    static NSByteCountFormatter *bcf = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        bcf = [[NSByteCountFormatter alloc] init];
        bcf.countStyle = NSByteCountFormatterCountStyleFile;
    });
    NSString *sizeStr = [bcf stringFromByteCount:patch.totalSize];
    
    NSString *targetName = patch.targetAppName.length ? patch.targetAppName : (patch.targetBundleID.length ? patch.targetBundleID : (patch.targetUUID.length ? patch.targetUUID : LOC(@"Chưa chọn App", @"No App Selected")));
    
    NSUInteger fileCount = patch.relativeFilePaths.count;
    if (fileCount > 0) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %lu tệp  •  %@", targetName, (unsigned long)fileCount, sizeStr];
    } else {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@", targetName, sizeStr];
    }
    
    // Nạp icon của app đích nếu có
    if (patch.targetBundleID.length) {
        UIImage *appIcon = [[AppIconManager sharedManager] iconForBundleID:patch.targetBundleID bundlePath:nil];
        if (appIcon) {
            cell.imageView.image = appIcon;
        } else {
            cell.imageView.image = [AppIconManager monogramIconForName:targetName bundleID:patch.targetBundleID size:CGSizeMake(40, 40)];
        }
    } else {
        cell.imageView.image = [UIImage systemImageNamed:@"bandage.fill"];
        cell.imageView.tintColor = patch.isApplied ? [UIColor systemGreenColor] : [UIColor systemGrayColor];
    }
    
    // Công tắc gạt áp dụng / khôi phục
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = patch.isApplied;
    sw.tag = indexPath.row;
    [sw addTarget:self action:@selector(onPatchSwitchToggled:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    
    return cell;
}

- (void)onPatchSwitchToggled:(UISwitch *)sender {
    NSUInteger index = sender.tag;
    NSArray<SFPatchItem *> *list = [SFPatchManager sharedManager].patches;
    if (index >= list.count) return;
    
    SFPatchItem *patch = list[index];
    BOOL targetState = sender.isOn;
    
    NSString *err = nil;
    BOOL ok = NO;
    if (targetState) {
        ok = [[SFPatchManager sharedManager] applyPatch:patch error:&err];
    } else {
        ok = [[SFPatchManager sharedManager] revertPatch:patch error:&err];
    }
    
    if (!ok) {
        sender.on = !targetState;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Thất Bại", @"Failed")
                                                                       message:err ?: LOC(@"Không thể áp dụng/khôi phục gói patch", @"Could not apply or revert patch")
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:index inSection:1], [NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
        NSString *msg = targetState ? [NSString stringWithFormat:LOC(@"Đã áp dụng '%@' thành công!", @"Applied '%@' successfully!"), patch.name]
                                    : [NSString stringWithFormat:LOC(@"Đã khôi phục dữ liệu gốc cho '%@'!", @"Reverted '%@' successfully!"), patch.name];
        [self showToast:msg];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    
    if (indexPath.section == 0 && indexPath.row == 1) {
        [self showBatchActionsSheet];
        return;
    }
    
    if (indexPath.section == 1) {
        NSArray<SFPatchItem *> *list = [SFPatchManager sharedManager].patches;
        if (indexPath.row >= list.count) return;
        SFPatchItem *patch = list[indexPath.row];
        [self showPatchDetailsSheetFor:patch atIndex:indexPath.row];
    }
}

- (void)showBatchActionsSheet {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(@"Thao tác hàng loạt", @"Batch Operations")
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Áp dụng TẤT CẢ Patch", @"Apply ALL Patches") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *err = nil;
        BOOL ok = [[SFPatchManager sharedManager] applyAllPatchesWithError:&err];
        [self.tableView reloadData];
        if (!ok) {
            [self showToast:[NSString stringWithFormat:@"%@: %@", LOC(@"Có lỗi xảy ra", @"Error"), err]];
        } else {
            [self showToast:LOC(@"Đã áp dụng tất cả gói patch!", @"Applied all patches successfully!")];
        }
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Khôi phục TẤT CẢ bản gốc", @"Revert ALL to Original") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        NSString *err = nil;
        BOOL ok = [[SFPatchManager sharedManager] revertAllPatchesWithError:&err];
        [self.tableView reloadData];
        if (!ok) {
            [self showToast:[NSString stringWithFormat:@"%@: %@", LOC(@"Có lỗi xảy ra", @"Error"), err]];
        } else {
            [self showToast:LOC(@"Đã khôi phục tất cả về bản gốc!", @"Reverted all patches successfully!")];
        }
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showPatchDetailsSheetFor:(SFPatchItem *)patch atIndex:(NSUInteger)index {
    NSString *subInfo = [NSString stringWithFormat:@"%@: %@\n%@: %@",
                         LOC(@"Ứng dụng", @"App"), patch.targetAppName ?: LOC(@"Chưa chọn", @"Not selected"),
                         LOC(@"Trạng thái", @"Status"), patch.isApplied ? LOC(@"Đang áp dụng", @"Applied") : LOC(@"Chưa áp dụng (Bản gốc)", @"Not applied (Original)")];
    
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:patch.name
                                                                   message:subInfo
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    
    NSString *toggleTitle = patch.isApplied ? LOC(@"Khôi phục Dữ liệu Gốc (Gỡ Patch)", @"Revert to Original (Remove Patch)")
                                            : LOC(@"Áp dụng Patch vào Ứng dụng", @"Apply Patch to App");
    [sheet addAction:[UIAlertAction actionWithTitle:toggleTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *err = nil;
        BOOL ok = patch.isApplied ? [[SFPatchManager sharedManager] revertPatch:patch error:&err]
                                  : [[SFPatchManager sharedManager] applyPatch:patch error:&err];
        if (!ok) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Lỗi", @"Error")
                                                                           message:err ?: LOC(@"Thao tác thất bại", @"Operation failed")
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        } else {
            [self showToast:patch.isApplied ? LOC(@"Đã áp dụng thành công!", @"Applied successfully!") : LOC(@"Đã khôi phục bản gốc!", @"Reverted successfully!")];
        }
        [self.tableView reloadData];
    }]];
    
    if (patch.targetContainerPath.length) {
        [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Mở Thư mục Container Ứng dụng", @"Open App Container Folder") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
            FileBrowserController *browser = [[FileBrowserController alloc] initWithPath:patch.targetContainerPath title:patch.targetAppName ?: patch.name];
            [self.navigationController pushViewController:browser animated:YES];
        }]];
    }
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Đổi Ứng dụng Đích", @"Change Target App") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self promptSelectAppForPatch:patch completion:^(BOOL changed) {
            if (changed) [self.tableView reloadData];
        }];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Xóa Gói Patch này", @"Delete Patch Package") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        if (patch.isApplied) {
            [[SFPatchManager sharedManager] revertPatch:patch error:nil];
        }
        [[SFPatchManager sharedManager] removePatchAtIndex:index];
        [self.tableView reloadData];
        [self showToast:LOC(@"Đã xóa gói patch!", @"Patch deleted!")];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Close") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1 && [SFPatchManager sharedManager].patches.count > 0) {
        return YES;
    }
    return NO;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == 1) {
        NSArray<SFPatchItem *> *list = [SFPatchManager sharedManager].patches;
        if (indexPath.row < list.count) {
            SFPatchItem *patch = list[indexPath.row];
            if (patch.isApplied) {
                [[SFPatchManager sharedManager] revertPatch:patch error:nil];
            }
            [[SFPatchManager sharedManager] removePatchAtIndex:indexPath.row];
            [self.tableView reloadData];
        }
    }
}

#pragma mark - Add Patch Flow

- (void)onAddPatchTapped {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(@"Thêm Gói Patch Mới", @"Add New Patch Package")
                                                                   message:LOC(@"Chọn nguồn tệp ZIP chứa cấu trúc (<bundleID>/Documents/...):", @"Choose ZIP archive source:")
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    
    // 1. Chọn file ZIP từ thiết bị (Tệp / iCloud / Downloads)
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Chọn file ZIP từ máy (Tệp / iCloud / Tải về)", @"Choose ZIP from Device (Files / iCloud)") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self presentDocumentPickerForZip];
    }]];
    
    // 2. Chọn file ZIP có sẵn trong Thư viện nội bộ
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Chọn file ZIP từ Thư viện nội bộ", @"Choose ZIP from App Documents") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self showInternalZipPicker];
    }]];
    
    // 3. Hướng dẫn cấu trúc
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hướng dẫn Cấu trúc File ZIP", @"ZIP Structure Guide") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        UIAlertController *info = [UIAlertController alertControllerWithTitle:LOC(@"Cấu trúc File ZIP Patch", @"Patch ZIP Structure")
                                                                      message:LOC(@"Cấu trúc thư mục chuẩn bên trong file ZIP:\n\n<BundleID>/Documents/...\n\nVí dụ đối với game Liên Quân Mobile:\ncom.garena.game.kgvn/Documents/...\n\nHệ thống sẽ tự động kiểm tra xem thiết bị đã cài đặt ứng dụng tương ứng chưa và tự động vá chính xác vào thư mục Documents của ứng dụng!",
                                                                                  @"Standard ZIP folder structure:\n\n<BundleID>/Documents/...\n\nExample for Arena of Valor:\ncom.garena.game.kgvn/Documents/...\n\nThe system will automatically check if the app is installed on your device and patch directly into the app's Documents folder!")
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [info addAction:[UIAlertAction actionWithTitle:LOC(@"Đã hiểu", @"Got it") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:info animated:YES completion:nil];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentDocumentPickerForZip {
    NSArray *types = @[@"public.zip-archive", @"com.pkware.zip-archive", @"public.archive", @"public.data"];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:types inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    if (picker.popoverPresentationController) {
        picker.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    
    BOOL isAccessing = [url startAccessingSecurityScopedResource];
    
    NSString *tempDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ImportedZips"];
    [[NSFileManager defaultManager] createDirectoryAtPath:tempDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *tempZip = [tempDir stringByAppendingPathComponent:url.lastPathComponent];
    [[NSFileManager defaultManager] removeItemAtPath:tempZip error:nil];
    
    NSError *cpErr = nil;
    BOOL copied = [[NSFileManager defaultManager] copyItemAtPath:url.path toPath:tempZip error:&cpErr];
    if (!copied || ![[NSFileManager defaultManager] fileExistsAtPath:tempZip]) {
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (data.length > 0) {
            [data writeToFile:tempZip atomically:YES];
        }
    }
    
    if (isAccessing) {
        [url stopAccessingSecurityScopedResource];
    }
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self importAndInstallZipFileAtPath:tempZip];
    });
}

- (void)showInternalZipPicker {
    NSString *docs = [ScopeManager appDocumentsPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:docs error:nil];
    
    NSMutableArray<NSString *> *zipFiles = [NSMutableArray array];
    for (NSString *file in items) {
        if ([file.pathExtension.lowercaseString isEqualToString:@"zip"]) {
            [zipFiles addObject:file];
        }
    }
    
    if (zipFiles.count == 0) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Chưa có file ZIP", @"No ZIP Files Found")
                                                                       message:LOC(@"Không tìm thấy tệp .zip nào trong Thư viện nội bộ của ứng dụng. Bạn có thể chép file zip vào Thư viện nội bộ hoặc dùng tùy chọn 'Chọn file ZIP từ máy'.",
                                                                                   @"No .zip files found in App Documents. Copy your zip file into App Documents or use 'Choose ZIP from Device'.")
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(@"Chọn file ZIP từ Thư viện nội bộ", @"Select ZIP from App Documents")
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    
    for (NSString *zipName in zipFiles) {
        [sheet addAction:[UIAlertAction actionWithTitle:zipName style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            NSString *fullPath = [docs stringByAppendingPathComponent:zipName];
            [self importAndInstallZipFileAtPath:fullPath];
        }]];
    }
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Import & Resolution Core

- (void)importAndInstallZipFileAtPath:(NSString *)zipPath {
    if (![[NSFileManager defaultManager] fileExistsAtPath:zipPath]) {
        [self showToast:LOC(@"Tệp ZIP không tồn tại", @"ZIP file does not exist")];
        return;
    }
    
    NSString *rawName = clean_zip_name(zipPath);
    NSString *patchName = rawName.length ? rawName : @"New Patch";
    NSString *patchID = [[NSUUID UUID] UUIDString];
    
    // 1. Giải nén thăm dò cấu trúc trước vào thư mục tạm thời
    NSString *probeDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"Probe_%@", patchID]];
    [[NSFileManager defaultManager] removeItemAtPath:probeDir error:nil];
    
    NSString *unzipErr = nil;
    if (!extract_zip_to_dir(zipPath, probeDir, &unzipErr)) {
        [[NSFileManager defaultManager] removeItemAtPath:probeDir error:nil];
        UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:LOC(@"Không Thể Giải Nén", @"Extraction Failed")
                                                                         message:unzipErr ?: LOC(@"Tệp ZIP bị hỏng hoặc không đúng định dạng.", @"The ZIP file is corrupted or invalid.")
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        [errAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:errAlert animated:YES completion:nil];
        return;
    }
    
    // 2. Nhận diện Bundle ID và thư mục nội dung (content root)
    NSString *detectedBundleID = nil;
    NSString *contentRoot = nil;
    detect_patch_info(probeDir, rawName, &detectedBundleID, &contentRoot);
    
    // Quét danh sách các tệp tin trong contentRoot
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    recursively_collect_files(contentRoot, @"", files);
    
    // Dọn dẹp thư mục tạm thăm dò
    [[NSFileManager defaultManager] removeItemAtPath:probeDir error:nil];
    
    // 3. Kiểm tra xem có nhận diện được Bundle ID không
    if (!detectedBundleID.length) {
        UIAlertController *noBundleAlert = [UIAlertController alertControllerWithTitle:LOC(@"Không Thể Nhận Diện Ứng Dụng", @"Cannot Identify App")
                                                                               message:LOC(@"Không tìm thấy thư mục Bundle ID của ứng dụng trong file ZIP.\n\nVui lòng đóng gói file ZIP theo định dạng:\n<BundleID>/Documents/...\n(Ví dụ: com.garena.game.kgvn/Documents/...)",
                                                                                           @"No Bundle ID folder found in the ZIP archive.\n\nPlease package the ZIP archive in the format:\n<BundleID>/Documents/...\n(e.g., com.garena.game.kgvn/Documents/...)")
                                                                        preferredStyle:UIAlertControllerStyleAlert];
        [noBundleAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đã hiểu", @"Got it") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:noBundleAlert animated:YES completion:nil];
        return;
    }
    
    // 4. Tự động kiểm tra xem thiết bị đã cài đặt ứng dụng mang Bundle ID này chưa
    SFFileItem *matchedApp = find_installed_app_by_bundle_id(detectedBundleID);
    if (!matchedApp) {
        NSString *errMsg = [NSString stringWithFormat:LOC(@"Không tìm thấy ứng dụng có Bundle ID '%@' trên thiết bị này.\n\nVui lòng cài đặt ứng dụng '%@' trước khi nạp gói patch.",
                                                          @"Application with Bundle ID '%@' was not found on this device.\n\nPlease install '%@' before importing this patch."),
                            detectedBundleID, detectedBundleID];
        UIAlertController *notInstalledAlert = [UIAlertController alertControllerWithTitle:LOC(@"Ứng Dụng Chưa Được Cài Đặt", @"App Not Installed")
                                                                                   message:errMsg
                                                                            preferredStyle:UIAlertControllerStyleAlert];
        [notInstalledAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đã hiểu", @"Got it") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:notInstalledAlert animated:YES completion:nil];
        return;
    }
    
    // 5. Ứng dụng đã được cài đặt! Sao chép file zip vào thư mục lưu trữ vĩnh viễn ~/Documents/Patches/
    NSString *storeDir = [[SFPatchManager sharedManager] patchesStoreDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:storeDir withIntermediateDirectories:YES attributes:nil error:nil];
    
    NSString *savedZipName = [NSString stringWithFormat:@"%@_%@.zip", patchID, rawName];
    NSString *savedZipPath = [storeDir stringByAppendingPathComponent:savedZipName];
    [[NSFileManager defaultManager] removeItemAtPath:savedZipPath error:nil];
    if (![[NSFileManager defaultManager] copyItemAtPath:zipPath toPath:savedZipPath error:nil]) {
        [ScopeManager copyItemAtPath:zipPath toPath:savedZipPath error:nil];
    }
    
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:savedZipPath error:nil];
    unsigned long long zipSize = [attrs fileSize];
    
    // 6. Tạo đối tượng SFPatchItem tự động hoàn toàn (không cần bất kỳ hộp thoại chọn app nào)
    SFPatchItem *patch = [[SFPatchItem alloc] init];
    patch.patchID = patchID;
    patch.name = patchName;
    patch.zipFileName = savedZipName;
    patch.zipFilePath = savedZipPath;
    patch.totalSize = zipSize;
    patch.targetAppName = matchedApp.appName ?: matchedApp.name;
    patch.targetBundleID = matchedApp.bundleID ?: detectedBundleID;
    patch.targetUUID = matchedApp.uuid ?: @"";
    patch.targetContainerPath = matchedApp.fullPath ?: @"";
    patch.relativeFilePaths = [files mutableCopy];
    
    [[SFPatchManager sharedManager] addPatch:patch];
    [self.tableView reloadData];
    
    // 7. Hỏi người dùng có muốn Áp dụng (Apply) ngay không
    [self promptApplyImmediatelyAfterImport:patch];
}

- (void)promptApplyImmediatelyAfterImport:(SFPatchItem *)patch {
    NSString *appDesc = patch.targetAppName.length ? patch.targetAppName : (patch.targetBundleID.length ? patch.targetBundleID : LOC(@"Ứng dụng", @"App"));
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Đã Thêm Gói Patch", @"Patch Added")
                                                                   message:[NSString stringWithFormat:LOC(@"Đã nhận diện ứng dụng '%@' (%@).\nGói patch gồm %lu tệp tin.\n\nBạn có muốn Áp dụng (Apply) vào ứng dụng ngay bây giờ không?",
                                                                                                          @"Detected '%@' (%@).\nPatch contains %lu files.\n\nDo you want to Apply it now?"),
                                                                            appDesc, patch.targetBundleID, (unsigned long)patch.relativeFilePaths.count]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Áp dụng ngay", @"Apply Now") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *err = nil;
        BOOL ok = [[SFPatchManager sharedManager] applyPatch:patch error:&err];
        [self.tableView reloadData];
        if (!ok) {
            [self showToast:[NSString stringWithFormat:@"%@: %@", LOC(@"Lỗi", @"Error"), err]];
        } else {
            [self showToast:[NSString stringWithFormat:LOC(@"Đã áp dụng '%@' thành công!", @"Applied '%@' successfully!"), patch.name]];
        }
    }]];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Để sau", @"Later") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)promptSelectAppForPatch:(SFPatchItem *)patch completion:(void (^)(BOOL changed))completion {
    NSArray<SFFileItem *> *installedApps = get_installed_application_containers();
    
    TargetAppPickerController *pickerVC = [[TargetAppPickerController alloc] init];
    pickerVC.allApps = installedApps;
    pickerVC.onAppSelected = ^(SFFileItem *app) {
        patch.targetAppName = app.appName ?: app.name;
        patch.targetBundleID = app.bundleID ?: @"";
        patch.targetUUID = app.uuid ?: app.name;
        patch.targetContainerPath = app.fullPath;
        [[SFPatchManager sharedManager] savePatches];
        if (completion) completion(YES);
    };
    
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:pickerVC];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)showToast:(NSString *)msg {
    UIAlertController *toast = [UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:toast animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [toast dismissViewControllerAnimated:YES completion:nil];
        });
    }];
}

@end
