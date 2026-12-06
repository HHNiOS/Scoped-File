//
//  PreloadManager.m
//  ScopedFilza
//

#import "PreloadManager.h"
#import "Localization.h"
#import "WQAccess.h"
#import "WQLaunchServices.h"
#import <sys/stat.h>
#import <dlfcn.h>

NSString *const kPreloadManagerStatusChangedNotification = @"kPreloadManagerStatusChangedNotification";
NSString *const kPreloadManagerDidFinishNotification = @"kPreloadManagerDidFinishNotification";

@implementation SFFileItem
@end

#pragma mark - App Icon Manager

@interface AppIconManager ()
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *iconCache;
@end

@implementation AppIconManager

+ (void)initialize {
    if (self == [AppIconManager class]) {
        dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_NOW);
    }
}

+ (instancetype)sharedManager {
    static AppIconManager *s_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_instance = [[AppIconManager alloc] init];
    });
    return s_instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _iconCache = [[NSCache alloc] init];
        _iconCache.countLimit = 500;
    }
    return self;
}

+ (UIImage *)monogramIconForName:(NSString *)name bundleID:(NSString *)bundleID size:(CGSize)size {
    CGFloat scale = [UIScreen mainScreen].scale;
    UIGraphicsBeginImageContextWithOptions(size, NO, scale);
    
    // Tính màu nền sống động dựa trên mã hash của bundleID
    NSUInteger hash = 5381;
    for (NSUInteger i = 0; i < bundleID.length; i++) {
        hash = ((hash << 5) + hash) + [bundleID characterAtIndex:i];
    }
    NSArray<UIColor *> *palette = @[
        [UIColor colorWithRed:0.00 green:0.48 blue:1.00 alpha:1.0], // Blue
        [UIColor colorWithRed:0.20 green:0.78 blue:0.35 alpha:1.0], // Green
        [UIColor colorWithRed:1.00 green:0.58 blue:0.00 alpha:1.0], // Orange
        [UIColor colorWithRed:0.69 green:0.32 blue:0.87 alpha:1.0], // Purple
        [UIColor colorWithRed:1.00 green:0.18 blue:0.33 alpha:1.0], // Pink
        [UIColor colorWithRed:0.35 green:0.78 blue:0.98 alpha:1.0], // Teal
        [UIColor colorWithRed:0.35 green:0.34 blue:0.84 alpha:1.0], // Indigo
        [UIColor colorWithRed:1.00 green:0.80 blue:0.00 alpha:1.0], // Yellow
        [UIColor colorWithRed:0.55 green:0.55 blue:0.58 alpha:1.0]  // Slate
    ];
    UIColor *bgColor = palette[hash % palette.count];
    
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:10.0];
    [bgColor setFill];
    [path fill];
    
    NSString *initials = @"";
    if (name.length > 0) {
        NSArray *words = [name componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (words.count >= 2 && [words[0] length] > 0 && [words[1] length] > 0) {
            initials = [NSString stringWithFormat:@"%C%C", [words[0] characterAtIndex:0], [words[1] characterAtIndex:0]];
        } else {
            initials = [name substringToIndex:MIN((NSUInteger)2, name.length)];
        }
    }
    initials = initials.uppercaseString;
    
    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: [UIColor whiteColor]
    };
    CGSize strSize = [initials sizeWithAttributes:attrs];
    CGRect strRect = CGRectMake((size.width - strSize.width) / 2.0, (size.height - strSize.height) / 2.0, strSize.width, strSize.height);
    [initials drawInRect:strRect withAttributes:attrs];
    
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (nullable UIImage *)iconForBundleID:(nullable NSString *)bundleID bundlePath:(nullable NSString *)bundlePath {
    if (!bundleID.length) return nil;
    
    UIImage *cached = [self.iconCache objectForKey:bundleID];
    if (cached) return cached;
    
    // 1. Thử qua LSApplicationProxy / LSApplicationWorkspace (Chuẩn nhất cho App Store & bên thứ 3)
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    id proxy = nil;
    if (proxyClass && [proxyClass respondsToSelector:NSSelectorFromString(@"applicationProxyForIdentifier:")]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        proxy = [proxyClass performSelector:NSSelectorFromString(@"applicationProxyForIdentifier:") withObject:bundleID];
        #pragma clang diagnostic pop
    }
    if (!proxy) {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        if (wsClass && [wsClass respondsToSelector:NSSelectorFromString(@"defaultWorkspace")]) {
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            id ws = [wsClass performSelector:NSSelectorFromString(@"defaultWorkspace")];
            if (ws && [ws respondsToSelector:NSSelectorFromString(@"applicationProxyForIdentifier:")]) {
                proxy = [ws performSelector:NSSelectorFromString(@"applicationProxyForIdentifier:") withObject:bundleID];
            }
            #pragma clang diagnostic pop
        }
    }
    
    NSString *resolvedBundlePath = bundlePath;
    if (proxy) {
        // 1.1. Lấy dữ liệu icon qua iconDataForVariant: (Thử các variant: 2 = Full App Icon 60pt, 1 = Spotlight, 0 = Settings)
        SEL iconDataSel = NSSelectorFromString(@"iconDataForVariant:");
        if ([proxy respondsToSelector:iconDataSel]) {
            for (NSNumber *v in @[@2, @1, @0, @3]) {
                @try {
                    #pragma clang diagnostic push
                    #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                    NSData *data = [proxy performSelector:iconDataSel withObject:v];
                    #pragma clang diagnostic pop
                    if (data && [data isKindOfClass:[NSData class]] && data.length > 0) {
                        UIImage *img = [UIImage imageWithData:data];
                        if (img && img.size.width > 0) {
                            [self.iconCache setObject:img forKey:bundleID];
                            return img;
                        }
                    }
                } @catch (NSException *e) {}
            }
        }
        
        // 1.2. Lấy bundleURL thực tế từ proxy nếu bundlePath chưa có
        if (!resolvedBundlePath.length && [proxy respondsToSelector:NSSelectorFromString(@"bundleURL")]) {
            @try {
                #pragma clang diagnostic push
                #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                NSURL *url = [proxy performSelector:NSSelectorFromString(@"bundleURL")];
                #pragma clang diagnostic pop
                if (url.path.length) resolvedBundlePath = url.path;
            } @catch (NSException *e) {}
        }
        if (!resolvedBundlePath.length && [proxy respondsToSelector:NSSelectorFromString(@"bundleContainerURL")]) {
            @try {
                #pragma clang diagnostic push
                #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                NSURL *burl = [proxy performSelector:NSSelectorFromString(@"bundleContainerURL")];
                #pragma clang diagnostic pop
                if (burl.path.length) {
                    NSArray *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:burl.path error:nil];
                    for (NSString *sub in items) {
                        if ([sub hasSuffix:@".app"]) {
                            resolvedBundlePath = [burl.path stringByAppendingPathComponent:sub];
                            break;
                        }
                    }
                }
            } @catch (NSException *e) {}
        }
    }
    
    // 2. Thử đọc file icon trực tiếp từ thư mục gói .app
    if (resolvedBundlePath.length) {
        UIImage *img = [self extractIconFromBundlePath:resolvedBundlePath];
        if (img) {
            [self.iconCache setObject:img forKey:bundleID];
            return img;
        }
    }
    
    // 3. Lấy từ private API của UIImage trên iOS
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:sel]) {
        CGFloat scale = [UIScreen mainScreen].scale;
        for (int fmt = 0; fmt <= 3; fmt++) {
            @try {
                typedef UIImage *(*IconFunc)(id, SEL, NSString *, int, CGFloat);
                IconFunc func = (IconFunc)[UIImage methodForSelector:sel];
                if (func) {
                    UIImage *img = func([UIImage class], sel, bundleID, fmt, scale);
                    if (img && img.size.width > 0) {
                        [self.iconCache setObject:img forKey:bundleID];
                        return img;
                    }
                }
            } @catch (NSException *e) {}
        }
    }
    
    return nil;
}

- (nullable UIImage *)extractIconFromBundlePath:(NSString *)bundlePath {
    if (!bundlePath.length) return nil;
    
    // 1. Kiểm tra Info.plist của bundle
    NSString *plistPath = [bundlePath stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    if (info) {
        id iconsDict = info[@"CFBundleIcons"];
        if ([iconsDict isKindOfClass:[NSDictionary class]]) {
            id primaryDict = iconsDict[@"CFBundlePrimaryIcon"];
            if ([primaryDict isKindOfClass:[NSDictionary class]]) {
                id iconFiles = primaryDict[@"CFBundleIconFiles"];
                if ([iconFiles isKindOfClass:[NSArray class]]) {
                    for (NSString *iconName in [(NSArray *)iconFiles reverseObjectEnumerator]) {
                        for (NSString *ext in @[@"@3x.png", @"@2x.png", @".png", @""]) {
                            NSString *fullCandidate = [bundlePath stringByAppendingPathComponent:[iconName stringByAppendingString:ext]];
                            if ([[NSFileManager defaultManager] fileExistsAtPath:fullCandidate]) {
                                UIImage *img = [UIImage imageWithContentsOfFile:fullCandidate];
                                if (img && img.size.width > 0) return img;
                            }
                        }
                    }
                }
            }
        }
        id simpleIcon = info[@"CFBundleIconFile"];
        if ([simpleIcon isKindOfClass:[NSString class]]) {
            for (NSString *ext in @[@"@3x.png", @"@2x.png", @".png", @""]) {
                NSString *fullCandidate = [bundlePath stringByAppendingPathComponent:[simpleIcon stringByAppendingString:ext]];
                if ([[NSFileManager defaultManager] fileExistsAtPath:fullCandidate]) {
                    UIImage *img = [UIImage imageWithContentsOfFile:fullCandidate];
                    if (img && img.size.width > 0) return img;
                }
            }
        }
    }
    
    // 2. Thử các tên file icon tiêu chuẩn
    NSArray *candidates = @[
        @"AppIcon60x60@3x.png",
        @"AppIcon60x60@2x.png",
        @"AppIcon76x76@2x~ipad.png",
        @"AppIcon83.5x83.5@2x~ipad.png",
        @"AppIcon-160x60@2x.png",
        @"AppIcon-160x60@3x.png",
        @"Icon-60@2x.png",
        @"Icon-60@3x.png",
        @"Icon-76@2x.png",
        @"Icon.png",
        @"icon.png"
    ];
    
    for (NSString *cand in candidates) {
        NSString *filePath = [bundlePath stringByAppendingPathComponent:cand];
        if ([[NSFileManager defaultManager] fileExistsAtPath:filePath]) {
            UIImage *img = [UIImage imageWithContentsOfFile:filePath];
            if (img && img.size.width > 0) return img;
        }
    }
    
    // 3. Quét tất cả file .png trong thư mục bundle có chứa từ 'icon' hoặc 'Icon'
    NSArray *allFiles = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:bundlePath error:nil];
    if (allFiles) {
        for (NSString *fn in allFiles) {
            if ([fn.lowercaseString hasSuffix:@".png"] && [fn.lowercaseString containsString:@"icon"]) {
                NSString *filePath = [bundlePath stringByAppendingPathComponent:fn];
                UIImage *img = [UIImage imageWithContentsOfFile:filePath];
                if (img && img.size.width > 30) return img;
            }
        }
    }
    
    return nil;
}

- (void)fetchIconForBundleID:(nullable NSString *)bundleID
                  bundlePath:(nullable NSString *)bundlePath
                  completion:(void (^)(UIImage * _Nullable icon))completion {
    if (!bundleID.length) {
        if (completion) completion(nil);
        return;
    }
    
    UIImage *cached = [self.iconCache objectForKey:bundleID];
    if (cached) {
        if (completion) completion(cached);
        return;
    }
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *img = [self iconForBundleID:bundleID bundlePath:bundlePath];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(img);
        });
    });
}

@end

@interface PreloadManager ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<SFFileItem *> *> *cache;
@property (nonatomic, strong) NSRecursiveLock *cacheLock;
@property (nonatomic, assign, readwrite) BOOL isPreloading;
@property (nonatomic, assign, readwrite) BOOL isFinished;
@property (nonatomic, assign, readwrite) NSUInteger totalItemsCount;
@property (nonatomic, copy, readwrite) NSString *statusMessage;
@end

@implementation PreloadManager

+ (instancetype)sharedManager {
    static PreloadManager *s_instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_instance = [[PreloadManager alloc] init];
    });
    return s_instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = [NSMutableDictionary dictionary];
        _cacheLock = [[NSRecursiveLock alloc] init];
        _isPreloading = NO;
        _isFinished = NO;
        _totalItemsCount = 0;
        _statusMessage = @"";
    }
    return self;
}

- (NSString *)standardizedNormalizedPath:(NSString *)path {
    if (!path.length) return @"";
    NSString *clean = [path stringByStandardizingPath];
    if (![clean hasPrefix:@"/private"] && [clean hasPrefix:@"/var"]) {
        clean = [@"/private" stringByAppendingString:clean];
    }
    return clean;
}

- (nullable NSArray<SFFileItem *> *)cachedItemsForPath:(NSString *)path {
    if (!path.length) return nil;
    NSString *norm = [self standardizedNormalizedPath:path];
    [self.cacheLock lock];
    NSArray<SFFileItem *> *items = self.cache[norm];
    [self.cacheLock unlock];
    return items;
}

- (void)setCachedItems:(NSArray<SFFileItem *> *)items forPath:(NSString *)path {
    if (!path.length || !items) return;
    NSString *norm = [self standardizedNormalizedPath:path];
    [self.cacheLock lock];
    self.cache[norm] = items;
    [self.cacheLock unlock];
}

- (void)clearCacheForPath:(nullable NSString *)path {
    [self.cacheLock lock];
    if (path.length) {
        NSString *norm = [self standardizedNormalizedPath:path];
        [self.cache removeObjectForKey:norm];
    } else {
        [self.cache removeAllObjects];
    }
    [self.cacheLock unlock];
}

- (void)updateStatus:(NSString *)message {
    @synchronized (self) {
        self.statusMessage = message;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kPreloadManagerStatusChangedNotification object:nil];
    });
}

- (void)startPreloading {
    @synchronized (self) {
        if (self.isPreloading) return;
        self.isPreloading = YES;
        self.isFinished = NO;
        self.statusMessage = LOC(@"Đang chuẩn bị dữ liệu container...", @"Preparing container data...");
    }
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // 1. Tải trước System Groups
        [self preloadSystemGroups];
        
        // 2. Tải trước System Data
        [self preloadSystemData];
        
        // 3. Tải trước LaunchServices Display Names & App/Extension/AppGroup Containers
        [self preloadLaunchServicesContainers];
        
        // 4. Kiểm tra quyền InternalDaemon nhanh gọn không block
        [self preloadInternalDaemons];
        
        // Tính tổng số lượng
        NSUInteger total = 0;
        [self.cacheLock lock];
        for (NSString *key in self.cache) {
            total += self.cache[key].count;
        }
        [self.cacheLock unlock];
        
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized (self) {
                self.isPreloading = NO;
                self.isFinished = YES;
                self.totalItemsCount = total;
                self.statusMessage = [NSString stringWithFormat:LOC(@"Đã sẵn sàng (%lu containers)", @"Ready (%lu containers)"), (unsigned long)total];
            }
            [[NSNotificationCenter defaultCenter] postNotificationName:kPreloadManagerDidFinishNotification object:nil];
            [[NSNotificationCenter defaultCenter] postNotificationName:kPreloadManagerStatusChangedNotification object:nil];
        });
    });
}

- (void)preloadSystemGroups {
    NSString *base = @"/private/var/containers/Shared/SystemGroup";
    NSArray *knownGroups = @[
        @"systemgroup.com.apple.configurationprofiles",
        @"systemgroup.com.apple.mobilegestaltcache",
        @"systemgroup.com.apple.cfprefsd",
        @"systemgroup.com.apple.lsd.iconscache",
        @"systemgroup.com.apple.lsd.identifiers",
        @"systemgroup.com.apple.ManagedSettings",
        @"systemgroup.com.apple.sharedpclogging",
        @"systemgroup.com.apple.media.shared.books",
        @"systemgroup.com.apple.nsurlstoragedresources",
        @"systemgroup.com.apple.pisco.suinfo",
        @"systemgroup.com.apple.icloud.findmydevice.managed",
        @"systemgroup.com.apple.mobilestoragemounter",
        @"systemgroup.com.apple.mobileactivationd",
        @"systemgroup.com.apple.sensorkit",
        @"systemgroup.com.apple.powerlog",
        @"systemgroup.com.apple.diagnosticextensionsd",
        @"systemgroup.com.apple.mediaanalysisd",
        @"systemgroup.com.apple.translationd",
        @"systemgroup.com.apple.chronod",
        @"systemgroup.com.apple.coreaudio",
        @"systemgroup.com.apple.ManagedConfiguration.ExternalTrust",
        @"systemgroup.com.apple.passd",
        @"systemgroup.com.apple.containermanagerd",
        @"systemgroup.com.apple.WebKit",
        @"systemgroup.com.apple.Safari",
        @"systemgroup.com.apple.bluetooth",
        @"systemgroup.com.apple.icloud.findmydeviced",
        @"systemgroup.com.apple.wifi"
    ];
    
    NSMutableArray<SFFileItem *> *dirs = [NSMutableArray array];
    for (NSString *grp in knownGroups) {
        NSString *sub = [base stringByAppendingPathComponent:grp];
        struct stat st;
        memset(&st, 0, sizeof(st));
        if (lstat(sub.fileSystemRepresentation, &st) == 0) {
            SFFileItem *item = [[SFFileItem alloc] init];
            item.name = grp;
            item.fullPath = sub;
            item.isDirectory = YES;
            item.containerLabel = LOC(@"Nhóm Hệ thống", @"System Group");
            item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
            [dirs addObject:item];
        }
    }
    
    [dirs sortUsingComparator:^NSComparisonResult(SFFileItem *obj1, SFFileItem *obj2) {
        return [obj1.name localizedStandardCompare:obj2.name];
    }];
    
    [self setCachedItems:dirs forPath:base];
    [self setCachedItems:dirs forPath:@"/var/containers/Shared/SystemGroup"];
}

- (void)preloadSystemData {
    NSString *base = @"/private/var/containers/Data/System";
    NSArray *knownSysData = @[
        @"com.apple.CoreTelephony",
        @"com.apple.securityd",
        @"com.apple.containermanagerd",
        @"com.apple.findmy",
        @"com.apple.locationd",
        @"com.apple.mediaserverd",
        @"com.apple.passd",
        @"com.apple.geod",
        @"com.apple.timed",
        @"com.apple.identityservicesd"
    ];
    
    NSMutableArray<SFFileItem *> *dirs = [NSMutableArray array];
    for (NSString *sys in knownSysData) {
        NSString *sub = [base stringByAppendingPathComponent:sys];
        struct stat st;
        memset(&st, 0, sizeof(st));
        if (lstat(sub.fileSystemRepresentation, &st) == 0) {
            SFFileItem *item = [[SFFileItem alloc] init];
            item.name = sys;
            item.fullPath = sub;
            item.isDirectory = YES;
            item.containerLabel = LOC(@"Dịch vụ Hệ thống", @"System Service");
            item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
            [dirs addObject:item];
        }
    }
    
    [dirs sortUsingComparator:^NSComparisonResult(SFFileItem *obj1, SFFileItem *obj2) {
        return [obj1.name localizedStandardCompare:obj2.name];
    }];
    
    [self setCachedItems:dirs forPath:base];
    [self setCachedItems:dirs forPath:@"/var/containers/Data/System"];
}

static BOOL sf_container_has_data(NSString *path) {
    if (!path.length) return NO;
    NSString *doc = [path stringByAppendingPathComponent:@"Documents"];
    struct stat st;
    if (lstat(doc.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) return YES;
    NSString *lib = [path stringByAppendingPathComponent:@"Library"];
    if (lstat(lib.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) return YES;
    return NO;
}

- (void)preloadLaunchServicesContainers {
    [self updateStatus:LOC(@"Đang phân tích cơ sở dữ liệu ứng dụng...", @"Analyzing LaunchServices database...")];
    wq_load_display_names();
    
    NSArray<NSString *> *allContainers = wq_ls_container_paths(nil);
    if (allContainers.count < 2) {
        // Kích hoạt tìm store LaunchServices nếu chưa có
        [self updateStatus:LOC(@"Đang quét vị trí LaunchServices...", @"Locating LaunchServices database...")];
        wq_enumerate(@"/private/var/mobile/Containers/Data/Application", 0, nil, nil);
        allContainers = wq_ls_container_paths(nil);
    }
    
    if (allContainers.count > 0) {
        NSMutableDictionary<NSString *, SFFileItem *> *uniqueAppGroups = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, SFFileItem *> *uniqueAppData = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, SFFileItem *> *uniquePlugins = [NSMutableDictionary dictionary];
        
        for (NSString *full in allContainers) {
            // Lớp 1: Kiểm tra xem tệp/thư mục có tồn tại thực tế trên đĩa không
            struct stat st;
            BOOL exists = (lstat(full.fileSystemRepresentation, &st) == 0);
            if (!exists && (errno == EPERM || errno == EACCES)) {
                exists = wq_stat(full, &st);
            }
            if (!exists || !S_ISDIR(st.st_mode)) {
                // Bỏ qua các container ma/cũ đã bị xóa khỏi đĩa nhưng còn lưu trong LaunchServices
                continue;
            }
            
            // Đảm bảo có thể truy cập được qua sandbox extension
            if (!wq_grant(full)) {
                continue;
            }
            
            NSString *name = [full lastPathComponent];
            NSString *label = wq_container_label(full);
            NSString *disp = wq_display_name(label);
            
            SFFileItem *item = [[SFFileItem alloc] init];
            item.fullPath = full;
            item.isDirectory = YES;
            item.uuid = name;
            item.bundleID = label;
            item.appName = (disp.length > 0) ? disp : (label.length > 0 ? label : name);
            item.bundlePath = wq_bundle_path_for_id(label);
            item.name = item.appName;
            item.containerLabel = label.length > 0 ? label : name;
            item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
            
            // Lớp 2: Khử trùng lặp thông minh - Mỗi ứng dụng chỉ giữ lại 1 container duy nhất hợp lệ, có dữ liệu và mới nhất
            NSString *dedupKey = (label.length > 0) ? label.lowercaseString : full;
            
            void (^insertOrUpdate)(NSMutableDictionary<NSString *, SFFileItem *> *) = ^(NSMutableDictionary<NSString *, SFFileItem *> *dict) {
                SFFileItem *existing = dict[dedupKey];
                if (!existing) {
                    dict[dedupKey] = item;
                } else {
                    BOOL itemHasData = sf_container_has_data(item.fullPath);
                    BOOL existHasData = sf_container_has_data(existing.fullPath);
                    if (itemHasData && !existHasData) {
                        dict[dedupKey] = item;
                    } else if (itemHasData == existHasData && [item.modificationDate compare:existing.modificationDate] == NSOrderedDescending) {
                        dict[dedupKey] = item;
                    }
                }
            };
            
            if ([full containsString:@"/Containers/Shared/AppGroup"]) {
                item.isAppContainer = NO;
                insertOrUpdate(uniqueAppGroups);
            } else if ([full containsString:@"/Containers/Data/Application"]) {
                item.isAppContainer = YES;
                insertOrUpdate(uniqueAppData);
            } else if ([full containsString:@"/Containers/Data/PluginKitPlugin"]) {
                item.isAppContainer = YES;
                insertOrUpdate(uniquePlugins);
            }
        }
        
        NSMutableArray<SFFileItem *> *appGroups = [NSMutableArray arrayWithArray:uniqueAppGroups.allValues];
        NSMutableArray<SFFileItem *> *appData = [NSMutableArray arrayWithArray:uniqueAppData.allValues];
        NSMutableArray<SFFileItem *> *plugins = [NSMutableArray arrayWithArray:uniquePlugins.allValues];
        
        NSComparator comp = ^NSComparisonResult(SFFileItem *obj1, SFFileItem *obj2) {
            return [obj1.name localizedStandardCompare:obj2.name];
        };
        [appGroups sortUsingComparator:comp];
        [appData sortUsingComparator:comp];
        [plugins sortUsingComparator:comp];
        
        [self setCachedItems:appGroups forPath:@"/private/var/mobile/Containers/Shared/AppGroup"];
        [self setCachedItems:appGroups forPath:@"/var/mobile/Containers/Shared/AppGroup"];
        
        [self setCachedItems:appData forPath:@"/private/var/mobile/Containers/Data/Application"];
        [self setCachedItems:appData forPath:@"/var/mobile/Containers/Data/Application"];
        
        [self setCachedItems:plugins forPath:@"/private/var/mobile/Containers/Data/PluginKitPlugin"];
        [self setCachedItems:plugins forPath:@"/var/mobile/Containers/Data/PluginKitPlugin"];
    }
}

- (void)preloadInternalDaemons {
    NSString *base = @"/private/var/mobile/Containers/Data/InternalDaemon";
    wq_grant(base);
    
    NSMutableArray<SFFileItem *> *daemons = [NSMutableArray array];
    NSMutableSet<NSString *> *seenPaths = [NSMutableSet set];
    
    // 1. Thử truy vấn qua libsystem_containermanager.dylib (Class 7 và các class daemon)
    void *mgr = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
    if (mgr) {
        typedef void *(*cq_create_fn)(void);
        typedef void (*cq_set_u64_fn)(void *, uint64_t);
        typedef void (*cq_iterate_fn)(void *, bool (^)(void *));
        typedef void (*cq_free_fn)(void *);
        typedef const char *(*co_get_path_fn)(void *);
        typedef const char *(*co_get_id_fn)(void *);
        
        cq_create_fn create = (cq_create_fn)dlsym(mgr, "container_query_create");
        cq_set_u64_fn setClass = (cq_set_u64_fn)dlsym(mgr, "container_query_set_class");
        cq_iterate_fn iterate = (cq_iterate_fn)dlsym(mgr, "container_query_iterate_results_sync");
        cq_free_fn freeQuery = (cq_free_fn)dlsym(mgr, "container_query_free");
        co_get_path_fn getPath = (co_get_path_fn)dlsym(mgr, "container_object_get_path");
        co_get_id_fn getIdentifier = (co_get_id_fn)dlsym(mgr, "container_object_get_identifier");
        if (!getIdentifier) getIdentifier = (co_get_id_fn)dlsym(mgr, "container_result_get_identifier");
        
        if (create && setClass && iterate && freeQuery && getPath) {
            const uint64_t daemonClasses[] = { 7, 0, 8, 10, 11, 13 };
            for (size_t i = 0; i < sizeof(daemonClasses) / sizeof(daemonClasses[0]); i++) {
                void *query = create();
                if (!query) continue;
                setClass(query, daemonClasses[i]);
                @try {
                    iterate(query, ^bool(void *object) {
                        if (!object) return true;
                        const char *cpath = getPath(object);
                        if (!cpath || !cpath[0]) return true;
                        NSString *p = [NSString stringWithUTF8String:cpath];
                        if (!p.length) return true;
                        
                        if ([p containsString:@"InternalDaemon"]) {
                            NSString *norm = [p stringByStandardizingPath];
                            if (![seenPaths containsObject:norm]) {
                                [seenPaths addObject:norm];
                                SFFileItem *item = [[SFFileItem alloc] init];
                                item.name = [norm lastPathComponent];
                                item.fullPath = norm;
                                item.isDirectory = YES;
                                const char *cid = getIdentifier ? getIdentifier(object) : NULL;
                                if (cid && cid[0]) {
                                    item.containerLabel = [NSString stringWithUTF8String:cid];
                                } else {
                                    item.containerLabel = wq_container_label(norm);
                                }
                                struct stat st;
                                BOOL exists = (lstat(norm.fileSystemRepresentation, &st) == 0);
                                if (!exists && (errno == EPERM || errno == EACCES)) exists = wq_stat(norm, &st);
                                if (!exists || !S_ISDIR(st.st_mode)) return true;
                                if (!wq_grant(norm)) return true;
                                
                                item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                                [daemons addObject:item];
                            }
                        }
                        return true;
                    });
                } @catch (NSException *ex) {}
                freeQuery(query);
            }
        }
        dlclose(mgr);
    }
    
    // 2. Thử liệt kê trực tiếp qua wq_list nếu được cấp quyền
    if (daemons.count == 0) {
        NSArray<NSString *> *filenames = wq_list(base, nil);
        if (filenames.count > 0) {
            for (NSString *name in filenames) {
                if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) continue;
                NSString *full = [base stringByAppendingPathComponent:name];
                if ([seenPaths containsObject:full]) continue;
                [seenPaths addObject:full];
                SFFileItem *item = [[SFFileItem alloc] init];
                item.name = name;
                item.fullPath = full;
                item.isDirectory = YES;
                item.containerLabel = wq_container_label(full);
                struct stat st;
                if (lstat(full.fileSystemRepresentation, &st) == 0) {
                    item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                } else {
                    item.modificationDate = [NSDate date];
                }
                [daemons addObject:item];
            }
        }
    }
    
    if (daemons.count > 0) {
        [daemons sortUsingComparator:^NSComparisonResult(SFFileItem *obj1, SFFileItem *obj2) {
            return [obj1.name localizedStandardCompare:obj2.name];
        }];
        [self setCachedItems:daemons forPath:base];
        [self setCachedItems:daemons forPath:@"/var/mobile/Containers/Data/InternalDaemon"];
    }
}

@end
