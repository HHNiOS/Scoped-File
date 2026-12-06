//
//  PreloadManager.h
//  ScopedFilza
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif
extern NSString *const kPreloadManagerStatusChangedNotification;
extern NSString *const kPreloadManagerDidFinishNotification;
#ifdef __cplusplus
}
#endif

@interface SFFileItem : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *fullPath;
@property (nonatomic, copy, nullable) NSString *containerLabel;
@property (nonatomic, assign) BOOL isDirectory;
@property (nonatomic, assign) unsigned long long size;
@property (nonatomic, strong) NSDate *modificationDate;
@property (nonatomic, copy, nullable) NSString *appName;
@property (nonatomic, copy, nullable) NSString *bundleID;
@property (nonatomic, copy, nullable) NSString *bundlePath;
@property (nonatomic, copy, nullable) NSString *uuid;
@property (nonatomic, assign) BOOL isAppContainer;
@end

@interface AppIconManager : NSObject
+ (instancetype)sharedManager;
+ (UIImage *)monogramIconForName:(NSString *)name bundleID:(NSString *)bundleID size:(CGSize)size;
- (nullable UIImage *)iconForBundleID:(nullable NSString *)bundleID bundlePath:(nullable NSString *)bundlePath;
- (void)fetchIconForBundleID:(nullable NSString *)bundleID
                  bundlePath:(nullable NSString *)bundlePath
                  completion:(void (^)(UIImage * _Nullable icon))completion;
@end

@interface PreloadManager : NSObject

+ (instancetype)sharedManager;

@property (nonatomic, readonly) BOOL isPreloading;
@property (nonatomic, readonly) BOOL isFinished;
@property (nonatomic, readonly) NSUInteger totalItemsCount;
@property (nonatomic, copy, readonly) NSString *statusMessage;

- (void)startPreloading;
- (nullable NSArray<SFFileItem *> *)cachedItemsForPath:(NSString *)path;
- (void)setCachedItems:(NSArray<SFFileItem *> *)items forPath:(NSString *)path;
- (void)clearCacheForPath:(nullable NSString *)path;

@end

NS_ASSUME_NONNULL_END
