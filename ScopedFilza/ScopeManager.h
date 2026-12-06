//
//  ScopeManager.h
//  ScopedFilza
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ScopedFolder : NSObject
@property (nonatomic, copy) NSString *nameVI;
@property (nonatomic, copy) NSString *nameEN;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *iconName;
@property (nonatomic, copy) NSString *subtitleVI;
@property (nonatomic, copy) NSString *subtitleEN;
@property (nonatomic, assign) BOOL isSystemScope;

- (NSString *)displayName;
- (NSString *)displaySubtitle;

+ (instancetype)folderWithNameVI:(NSString *)nameVI
                          nameEN:(NSString *)nameEN
                            path:(NSString *)path
                        iconName:(NSString *)iconName
                      subtitleVI:(NSString *)subtitleVI
                      subtitleEN:(NSString *)subtitleEN;
@end

@interface SFClipboardItem : NSObject
@property (nonatomic, copy) NSString *sourcePath;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) BOOL isCut;
@property (nonatomic, assign) BOOL isDirectory;
@end

@interface SFClipboard : NSObject
@property (nonatomic, strong, nullable) SFClipboardItem *currentItem;
+ (instancetype)sharedClipboard;
- (void)copyItemAtPath:(NSString *)path name:(NSString *)name isDirectory:(BOOL)isDir;
- (void)cutItemAtPath:(NSString *)path name:(NSString *)name isDirectory:(BOOL)isDir;
- (void)clear;
- (BOOL)hasItem;
@end

@interface ScopeManager : NSObject

+ (instancetype)sharedManager;

// Đường dẫn Documents nội bộ của ứng dụng
+ (NSString *)appDocumentsPath;

// Các hàm sao chép, di chuyển, xóa, đổi tên, nén/giải nén tệp/thư mục an toàn
+ (BOOL)copyItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSString *_Nullable *_Nullable)error;
+ (BOOL)moveItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSString *_Nullable *_Nullable)error;
+ (BOOL)deleteItemRecursive:(NSString *)path error:(NSString *_Nullable *_Nullable)error;
+ (BOOL)renameItemAtPath:(NSString *)path newName:(NSString *)newName error:(NSString *_Nullable *_Nullable)error;
+ (BOOL)unzipFileAtPath:(NSString *)zipPath toDirectory:(NSString *)destDir error:(NSString *_Nullable *_Nullable)error;
+ (BOOL)zipItemAtPath:(NSString *)sourcePath toZipPath:(NSString *)zipPath error:(NSString *_Nullable *_Nullable)error;
+ (NSUInteger)importItemsAtURLs:(NSArray<NSURL *> *)urls toDirectory:(NSString *)destDir errors:(NSMutableArray<NSString *> *_Nullable)errors;

// Danh sách các thư mục gốc được cấp phép truy cập
@property (nonatomic, strong, readonly) ScopedFolder *internalDocumentsFolder;
@property (nonatomic, strong, readonly) NSArray<ScopedFolder *> *allowedFolders;

// Kiểm tra một đường dẫn có nằm trong ranh giới an toàn cho phép không
- (BOOL)isPathAllowed:(NSString *)path;

// Thêm một thư mục vào danh sách cấp phép
- (void)addCustomFolder:(NSString *)path name:(NSString *)name;

// Xóa thư mục tùy chỉnh
- (void)removeCustomFolderAtIndex:(NSUInteger)index;

@end

NS_ASSUME_NONNULL_END
