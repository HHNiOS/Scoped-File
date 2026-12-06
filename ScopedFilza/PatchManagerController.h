//
//  PatchManagerController.h
//  ScopedFilza
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFPatchItem : NSObject
@property (nonatomic, copy) NSString *patchID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *zipFileName;
@property (nonatomic, copy) NSString *zipFilePath;
@property (nonatomic, copy) NSString *targetAppName;
@property (nonatomic, copy) NSString *targetBundleID;
@property (nonatomic, copy) NSString *targetUUID;
@property (nonatomic, copy) NSString *targetContainerPath;
@property (nonatomic, strong) NSMutableArray<NSString *> *relativeFilePaths;
@property (nonatomic, strong) NSMutableArray<NSString *> *backedUpRelativePaths;
@property (nonatomic, strong) NSMutableArray<NSString *> *newlyCreatedRelativePaths;
@property (nonatomic, assign) BOOL isApplied;
@property (nonatomic, copy) NSString *note;
@property (nonatomic, strong) NSDate *dateModified;
@property (nonatomic, assign) unsigned long long totalSize;

- (NSDictionary *)toDictionary;
+ (instancetype)fromDictionary:(NSDictionary *)dict;
@end

@interface SFPatchManager : NSObject
@property (nonatomic, strong, readonly) NSArray<SFPatchItem *> *patches;

+ (instancetype)sharedManager;
- (void)addPatch:(SFPatchItem *)patch;
- (void)removePatchAtIndex:(NSUInteger)index;
- (BOOL)applyPatch:(SFPatchItem *)patch error:(NSString *_Nullable *_Nullable)errorText;
- (BOOL)revertPatch:(SFPatchItem *)patch error:(NSString *_Nullable *_Nullable)errorText;
- (BOOL)applyAllPatchesWithError:(NSString *_Nullable *_Nullable)errorText;
- (BOOL)revertAllPatchesWithError:(NSString *_Nullable *_Nullable)errorText;
- (void)savePatches;
- (void)loadPatches;
@end

@interface PatchManagerController : UITableViewController <UIDocumentPickerDelegate>

- (instancetype)init;
- (void)importAndInstallZipFileAtPath:(NSString *)zipPath;

@end

NS_ASSUME_NONNULL_END
