//
//  FileBrowserController.m
//  ScopedFilza
//

#import "FileBrowserController.h"
#import "ScopeManager.h"
#import "FileViewerController.h"
#import "PatchManagerController.h"
#import "Localization.h"
#import "PreloadManager.h"
#import "WQAccess.h"
#import "WQLaunchServices.h"
#import <sys/stat.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>

typedef SFFileItem FileItem;

#pragma mark - Modern Loading HUD View

@interface ModernLoadingView : UIView
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIActivityIndicatorView *activityIndicator;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *statusLabel;
- (void)setTitle:(NSString *)title status:(NSString *)status;
@end

@implementation ModernLoadingView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        
        // Hộp Card mờ phong cách iOS hiện đại (Frosted Glass Card)
        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
        _blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
        _blurView.layer.cornerRadius = 20.0;
        _blurView.layer.masksToBounds = YES;
        _blurView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        _blurView.layer.borderWidth = 1.0;
        _blurView.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_blurView];
        
        // Spinner xoay lớn màu xanh Apple
        _activityIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
        _activityIndicator.color = [UIColor systemBlueColor];
        _activityIndicator.translatesAutoresizingMaskIntoConstraints = NO;
        [_activityIndicator startAnimating];
        [_blurView.contentView addSubview:_activityIndicator];
        
        // Tiêu đề trạng thái đậm
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        _titleLabel.textColor = [UIColor labelColor];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [_blurView.contentView addSubview:_titleLabel];
        
        // Dòng phụ hiển thị tiến trình quét động
        _statusLabel = [[UILabel alloc] init];
        _statusLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        _statusLabel.textColor = [UIColor secondaryLabelColor];
        _statusLabel.textAlignment = NSTextAlignmentCenter;
        _statusLabel.numberOfLines = 2;
        _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [_blurView.contentView addSubview:_statusLabel];
        
        [NSLayoutConstraint activateConstraints:@[
            [_blurView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_blurView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-35],
            [_blurView.widthAnchor constraintEqualToConstant:250],
            [_blurView.heightAnchor constraintEqualToConstant:150],
            
            [_activityIndicator.centerXAnchor constraintEqualToAnchor:_blurView.contentView.centerXAnchor],
            [_activityIndicator.topAnchor constraintEqualToAnchor:_blurView.contentView.topAnchor constant:22],
            
            [_titleLabel.topAnchor constraintEqualToAnchor:_activityIndicator.bottomAnchor constant:14],
            [_titleLabel.leadingAnchor constraintEqualToAnchor:_blurView.contentView.leadingAnchor constant:12],
            [_titleLabel.trailingAnchor constraintEqualToAnchor:_blurView.contentView.trailingAnchor constant:-12],
            
            [_statusLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:6],
            [_statusLabel.leadingAnchor constraintEqualToAnchor:_blurView.contentView.leadingAnchor constant:12],
            [_statusLabel.trailingAnchor constraintEqualToAnchor:_blurView.contentView.trailingAnchor constant:-12]
        ]];
    }
    return self;
}

- (void)setTitle:(NSString *)title status:(NSString *)status {
    self.titleLabel.text = title;
    self.statusLabel.text = status;
}

@end

#pragma mark - Application Container Custom Cell

@interface ApplicationItemCell : UITableViewCell
@property (nonatomic, strong) UIImageView *appIconView;
@property (nonatomic, strong) UILabel *appNameLabel;
@property (nonatomic, strong) UILabel *bundleIdLabel;
@property (nonatomic, strong) UIButton *infoButton;
@property (nonatomic, copy, nullable) void (^onInfoTapped)(void);
- (void)configureWithItem:(FileItem *)item;
@end

@implementation ApplicationItemCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.accessoryType = UITableViewCellAccessoryNone;
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
        
        // Icon Ứng dụng
        _appIconView = [[UIImageView alloc] init];
        _appIconView.contentMode = UIViewContentModeScaleAspectFit;
        _appIconView.layer.cornerRadius = 10.0;
        _appIconView.layer.masksToBounds = YES;
        _appIconView.layer.borderWidth = 0.5;
        _appIconView.layer.borderColor = [UIColor separatorColor].CGColor;
        _appIconView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_appIconView];
        
        // Nút (i) ấn để hiển thị thêm thông tin
        _infoButton = [UIButton buttonWithType:UIButtonTypeCustom];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightRegular];
        [_infoButton setImage:[UIImage systemImageNamed:@"info.circle" withConfiguration:cfg] forState:UIControlStateNormal];
        _infoButton.tintColor = [UIColor systemBlueColor];
        _infoButton.translatesAutoresizingMaskIntoConstraints = NO;
        [_infoButton addTarget:self action:@selector(handleInfoTap) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_infoButton];
        
        // Dòng trên: Tên ứng dụng
        _appNameLabel = [[UILabel alloc] init];
        _appNameLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        _appNameLabel.textColor = [UIColor labelColor];
        _appNameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _appNameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_appNameLabel];
        
        // Dòng dưới: Bundle ID
        _bundleIdLabel = [[UILabel alloc] init];
        _bundleIdLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        _bundleIdLabel.textColor = [UIColor secondaryLabelColor];
        _bundleIdLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _bundleIdLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_bundleIdLabel];
        
        [NSLayoutConstraint activateConstraints:@[
            [_appIconView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_appIconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_appIconView.widthAnchor constraintEqualToConstant:46],
            [_appIconView.heightAnchor constraintEqualToConstant:46],
            
            [_infoButton.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-8],
            [_infoButton.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_infoButton.widthAnchor constraintEqualToConstant:44],
            [_infoButton.heightAnchor constraintEqualToConstant:44],
            
            [_appNameLabel.leadingAnchor constraintEqualToAnchor:_appIconView.trailingAnchor constant:12],
            [_appNameLabel.trailingAnchor constraintEqualToAnchor:_infoButton.leadingAnchor constant:-8],
            [_appNameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:13],
            
            [_bundleIdLabel.leadingAnchor constraintEqualToAnchor:_appNameLabel.leadingAnchor],
            [_bundleIdLabel.trailingAnchor constraintEqualToAnchor:_appNameLabel.trailingAnchor],
            [_bundleIdLabel.topAnchor constraintEqualToAnchor:_appNameLabel.bottomAnchor constant:3]
        ]];
    }
    return self;
}

- (void)handleInfoTap {
    if (self.onInfoTapped) self.onInfoTapped();
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.appIconView.image = nil;
    self.appNameLabel.text = nil;
    self.bundleIdLabel.text = nil;
    self.onInfoTapped = nil;
}

- (void)configureWithItem:(FileItem *)item {
    self.appNameLabel.text = item.appName.length ? item.appName : item.name;
    self.bundleIdLabel.text = item.bundleID.length ? item.bundleID : item.containerLabel;
    
    NSString *bundleID = item.bundleID.length ? item.bundleID : item.containerLabel;
    NSString *bundlePath = item.bundlePath;
    NSString *disp = item.appName.length ? item.appName : item.name;
    
    // Đặt Monogram icon sắc nét, đầy màu sắc theo thương hiệu làm placeholder ngay lập tức, không để đen hoặc trắng
    self.appIconView.image = [AppIconManager monogramIconForName:disp bundleID:bundleID size:CGSizeMake(46, 46)];
    self.appIconView.backgroundColor = [UIColor clearColor];
    
    // Nạp icon thực tế của ứng dụng (hỗ trợ App Store & bên thứ 3)
    UIImage *cached = [[AppIconManager sharedManager] iconForBundleID:bundleID bundlePath:bundlePath];
    if (cached) {
        self.appIconView.image = cached;
    } else {
        [[AppIconManager sharedManager] fetchIconForBundleID:bundleID bundlePath:bundlePath completion:^(UIImage * _Nullable icon) {
            if (icon) {
                self.appIconView.image = icon;
            }
        }];
    }
}

@end

#pragma mark - FileBrowserController

@interface FileBrowserController () <UISearchResultsUpdating, UIDocumentPickerDelegate>
@property (nonatomic, copy) NSString *displayTitle;
@property (nonatomic, strong) NSArray<FileItem *> *allItems;
@property (nonatomic, strong) NSArray<FileItem *> *filteredItems;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) ModernLoadingView *loadingView;
@end

@implementation FileBrowserController

- (instancetype)initWithPath:(NSString *)path title:(nullable NSString *)title {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _currentPath = [path copy];
        _displayTitle = [title.length > 0 ? title : [path lastPathComponent] copy];
        // Để rỗng self.title để UIKit không bao giờ sinh Large Title hay làm hỏng chữ nút Back
        self.title = @"";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    
    // Tắt Large Title trong màn hình duyệt tệp để tránh lặp đè chữ
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.backButtonTitle = @"";
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    if (@available(iOS 14.0, *)) {
        self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    }
    
    // Tiêu đề thanh điều hướng chuẩn, không dùng titleView để tránh lỗi UI lặp chữ
    self.title = @"";
    self.navigationItem.title = self.displayTitle;
    self.navigationItem.titleView = nil;
    
    // Kiểm tra phạm vi
    if (![[ScopeManager sharedManager] isPathAllowed:self.currentPath]) {
        [self showScopeErrorAndExit];
        return;
    }
    
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.tableView.tableFooterView = [UIView new];
    self.tableView.rowHeight = 64.0;
    
    // Search Controller
    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = LOC(@"Tìm tệp hoặc thư mục...", @"Search files or folders...");
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = YES;
    self.definesPresentationContext = YES;
    
    // Refresh control
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(loadDirectoryContentsManual) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    
    // Navigation bar buttons
    UIBarButtonItem *addBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                            target:self
                                                                            action:@selector(showAddMenu)];
    UIBarButtonItem *moreBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
                                                                style:UIBarButtonItemStylePlain
                                                               target:self
                                                               action:@selector(showMoreMenu)];
    self.navigationItem.rightBarButtonItems = @[moreBtn, addBtn];
    
    // Empty label
    self.emptyLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 300, 120)];
    self.emptyLabel.text = LOC(@"Thư mục trống", @"Empty folder");
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textColor = [UIColor secondaryLabelColor];
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.emptyLabel.hidden = YES;
    self.tableView.backgroundView = self.emptyLabel;
    
    // Loading HUD View
    self.loadingView = [[ModernLoadingView alloc] initWithFrame:self.view.bounds];
    self.loadingView.hidden = YES;
    [self.view addSubview:self.loadingView];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onLanguageChanged)
                                                 name:kAppLanguageDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onPreloadFinished)
                                                 name:kPreloadManagerDidFinishNotification
                                               object:nil];
    
    [self loadDirectoryContents];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)onPreloadFinished {
    NSString *normPath = [self standardizedNormalizedPath:self.currentPath];
    NSArray<FileItem *> *cached = [[PreloadManager sharedManager] cachedItemsForPath:normPath];
    if (cached.count > 0 && self.allItems.count == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            self.allItems = cached;
            [self updateFilteredItems];
            self.emptyLabel.hidden = YES;
            [self.tableView reloadData];
        });
    }
}

- (void)onLanguageChanged {
    self.searchController.searchBar.placeholder = LOC(@"Tìm tệp hoặc thư mục...", @"Search files or folders...");
    [self.tableView reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.title = @"";
    self.navigationItem.title = self.displayTitle;
    self.navigationItem.titleView = nil;
    
    // Nếu danh sách chưa có dữ liệu thì nạp, nếu đã có dữ liệu rồi thì giữ nguyên không quét lại gây đơ/đen màn hình
    if (self.allItems.count == 0) {
        [self loadDirectoryContents];
    }
}

#pragma mark - Scope Enforcement

- (void)showScopeErrorAndExit {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Vi phạm Ranh giới (Scope)", @"Scope Boundary Violation")
                                                                   message:[NSString stringWithFormat:LOC(@"Đường dẫn nằm ngoài phạm vi an toàn:\n%@",
                                                                                                          @"Path is outside allowed scope boundaries:\n%@"), self.currentPath]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Quay lại", @"Go Back") style:UIAlertActionStyleCancel handler:^(UIAlertAction * _Nonnull action) {
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Loading HUD Helpers

- (void)showLoadingViewWithTitle:(NSString *)title status:(NSString *)status {
    [self.loadingView setTitle:title status:status];
    self.loadingView.alpha = 0.0;
    self.loadingView.hidden = NO;
    [self.view bringSubviewToFront:self.loadingView];
    [UIView animateWithDuration:0.2 animations:^{
        self.loadingView.alpha = 1.0;
    }];
}

- (void)updateLoadingStatus:(NSString *)title status:(NSString *)status {
    [self.loadingView setTitle:title status:status];
}

- (void)hideLoadingView {
    if (self.loadingView.hidden) return;
    [UIView animateWithDuration:0.25 animations:^{
        self.loadingView.alpha = 0.0;
    } completion:^(BOOL finished) {
        self.loadingView.hidden = YES;
    }];
}

#pragma mark - Data Loading

- (NSString *)standardizedNormalizedPath:(NSString *)path {
    NSString *clean = [path stringByStandardizingPath];
    if (![clean hasPrefix:@"/private"] && [clean hasPrefix:@"/var"]) {
        clean = [@"/private" stringByAppendingString:clean];
    }
    return clean;
}

- (void)loadDirectoryContentsManual {
    NSString *normPath = [self standardizedNormalizedPath:self.currentPath];
    [[PreloadManager sharedManager] clearCacheForPath:normPath];
    [self loadDirectoryContents];
}

- (void)loadDirectoryContents {
    if (![[ScopeManager sharedManager] isPathAllowed:self.currentPath]) {
        [self showScopeErrorAndExit];
        return;
    }
    
    NSString *targetPath = self.currentPath;
    NSString *normPath = [self standardizedNormalizedPath:targetPath];
    BOOL isManualRefresh = self.refreshControl.isRefreshing;
    
    // Kiểm tra bộ nhớ đệm Preload Cache: Nếu có sẵn thì nạp tức thì trong 0 giây!
    if (!isManualRefresh) {
        NSArray<FileItem *> *cached = [[PreloadManager sharedManager] cachedItemsForPath:normPath];
        if (cached.count > 0) {
            self.allItems = cached;
            [self updateFilteredItems];
            self.emptyLabel.hidden = YES;
            [self.tableView reloadData];
            return;
        }
    }
    
    // Hiển thị giao diện Loading Card chuyên nghiệp nếu chưa có dữ liệu trong view
    if (self.allItems.count == 0) {
        if ([PreloadManager sharedManager].isPreloading) {
            [self showLoadingViewWithTitle:LOC(@"Đang chuẩn bị dữ liệu...", @"Preloading data...")
                                    status:LOC(@"Hệ thống đang nạp trước danh sách container trong nền...", @"Loading container list in background...")];
        } else {
            [self showLoadingViewWithTitle:LOC(@"Đang tải dữ liệu...", @"Loading data...")
                                    status:LOC(@"Hệ thống đang quét các phân vùng container...", @"Scanning container partitions...")];
        }
    }
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<FileItem *> *dirs = [NSMutableArray array];
        NSMutableArray<FileItem *> *files = [NSMutableArray array];
        __block NSString *err = nil;
        
        // TRƯỜNG HỢP 1: System Groups (/private/var/containers/Shared/SystemGroup)
        if ([normPath isEqualToString:@"/private/var/containers/Shared/SystemGroup"]) {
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
            
            for (NSString *grp in knownGroups) {
                NSString *sub = [targetPath stringByAppendingPathComponent:grp];
                struct stat st;
                memset(&st, 0, sizeof(st));
                if (lstat(sub.fileSystemRepresentation, &st) == 0) {
                    FileItem *item = [[FileItem alloc] init];
                    item.name = grp;
                    item.fullPath = sub;
                    item.isDirectory = YES;
                    item.containerLabel = LOC(@"Nhóm Hệ thống", @"System Group");
                    item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                    [dirs addObject:item];
                }
            }
        }
        // TRƯỜNG HỢP 2: System Data (/private/var/containers/Data/System)
        else if ([normPath isEqualToString:@"/private/var/containers/Data/System"]) {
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
            for (NSString *sys in knownSysData) {
                NSString *sub = [targetPath stringByAppendingPathComponent:sys];
                struct stat st;
                memset(&st, 0, sizeof(st));
                if (lstat(sub.fileSystemRepresentation, &st) == 0) {
                    FileItem *item = [[FileItem alloc] init];
                    item.name = sys;
                    item.fullPath = sub;
                    item.isDirectory = YES;
                    item.containerLabel = LOC(@"Dịch vụ Hệ thống", @"System Service");
                    item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                    [dirs addObject:item];
                }
            }
        }
        // TRƯỜNG HỢP 3: InternalDaemon - Kiểm tra cache, query container manager và fallback wq_list
        else if ([normPath isEqualToString:@"/private/var/mobile/Containers/Data/InternalDaemon"] ||
                 [normPath isEqualToString:@"/var/mobile/Containers/Data/InternalDaemon"]) {
            
            NSArray<FileItem *> *cached = [[PreloadManager sharedManager] cachedItemsForPath:normPath];
            if (cached.count > 0) {
                [dirs addObjectsFromArray:cached];
            } else {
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
                        NSMutableSet<NSString *> *seen = [NSMutableSet set];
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
                                    if ([p containsString:@"InternalDaemon"]) {
                                        NSString *clean = [p stringByStandardizingPath];
                                        if (![seen containsObject:clean]) {
                                            [seen addObject:clean];
                                            FileItem *item = [[FileItem alloc] init];
                                            item.name = [clean lastPathComponent];
                                            item.fullPath = clean;
                                            item.isDirectory = YES;
                                            const char *cid = getIdentifier ? getIdentifier(object) : NULL;
                                            if (cid && cid[0]) {
                                                item.containerLabel = [NSString stringWithUTF8String:cid];
                                            } else {
                                                item.containerLabel = wq_container_label(clean);
                                            }
                                            struct stat st;
                                            BOOL exists = (lstat(clean.fileSystemRepresentation, &st) == 0);
                                            if (!exists && (errno == EPERM || errno == EACCES)) exists = wq_stat(clean, &st);
                                            if (!exists || !S_ISDIR(st.st_mode)) return true;
                                            if (!wq_grant(clean)) return true;
                                            item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                                            [dirs addObject:item];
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
                
                if (dirs.count == 0) {
                    wq_grant(targetPath);
                    NSArray<NSString *> *filenames = wq_list(targetPath, nil);
                    if (filenames.count > 0) {
                        for (NSString *name in filenames) {
                            if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) continue;
                            NSString *full = [targetPath stringByAppendingPathComponent:name];
                            FileItem *item = [[FileItem alloc] init];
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
                            [dirs addObject:item];
                        }
                    }
                }
                
                if (dirs.count == 0) {
                    err = LOC(@"Phân vùng Dịch vụ hệ thống nội bộ (Internal Daemons) được bảo vệ bởi Sandbox của iOS trên thiết bị này.",
                              @"Internal Daemons partition is restricted by the iOS Sandbox on this device.");
                }
            }
        }
        // TRƯỜNG HỢP 4: Container Parents (Application, PluginKitPlugin, Shared AppGroup)
        else if ([@[@"/private/var/mobile/Containers/Data/Application",
                    @"/private/var/mobile/Containers/Data/PluginKitPlugin",
                    @"/private/var/mobile/Containers/Shared/AppGroup"] containsObject:normPath]) {
            
            // Ưu tiên nạp nhanh từ cơ sở dữ liệu LaunchServices
            NSArray<NSString *> *childPaths = nil;
            NSArray<NSString *> *lsAll = wq_ls_container_paths(nil);
            if (lsAll.count > 0) {
                NSMutableArray<NSString *> *matched = [NSMutableArray array];
                for (NSString *p in lsAll) {
                    if ([p containsString:normPath] || [normPath hasSuffix:[p stringByDeletingLastPathComponent]]) {
                        if ([p.stringByDeletingLastPathComponent isEqualToString:normPath] ||
                            [[self standardizedNormalizedPath:p.stringByDeletingLastPathComponent] isEqualToString:normPath]) {
                            [matched addObject:p];
                        }
                    }
                }
                if (matched.count > 0) childPaths = matched;
            }
            
            if (!childPaths) {
                // Quét containers kết hợp báo cáo tiến trình theo thời gian thực lên giao diện Loading
                childPaths = wq_enumerate(targetPath, 0, nil, ^(int64_t done, int64_t total, NSUInteger found) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self updateLoadingStatus:LOC(@"Đang quét container...", @"Scanning containers...")
                                           status:[NSString stringWithFormat:LOC(@"Đã tìm thấy: %lu container", @"Found: %lu containers"), (unsigned long)found]];
                    });
                });
            }
            
            if (childPaths.count > 0) {
                NSMutableDictionary<NSString *, FileItem *> *uniqueDirs = [NSMutableDictionary dictionary];
                for (NSString *full in childPaths) {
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
                    
                    FileItem *item = [[FileItem alloc] init];
                    item.fullPath = full;
                    item.isDirectory = YES;
                    item.uuid = name;
                    item.bundleID = label;
                    item.appName = (disp.length > 0) ? disp : (label.length > 0 ? label : name);
                    item.bundlePath = wq_bundle_path_for_id(label);
                    item.name = item.appName;
                    item.containerLabel = label.length > 0 ? label : name;
                    item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                    if ([normPath isEqualToString:@"/private/var/mobile/Containers/Data/Application"] ||
                        [normPath isEqualToString:@"/private/var/mobile/Containers/Data/PluginKitPlugin"]) {
                        item.isAppContainer = YES;
                    }
                    
                    // Lớp 2: Khử trùng lặp thông minh - Mỗi ứng dụng chỉ giữ lại 1 container duy nhất hợp lệ, có dữ liệu và mới nhất
                    NSString *dedupKey = (label.length > 0) ? label.lowercaseString : full;
                    FileItem *existing = uniqueDirs[dedupKey];
                    if (!existing) {
                        uniqueDirs[dedupKey] = item;
                    } else {
                        BOOL itemHasData = wq_item_container_has_data(item.fullPath);
                        BOOL existHasData = wq_item_container_has_data(existing.fullPath);
                        if (itemHasData && !existHasData) {
                            uniqueDirs[dedupKey] = item;
                        } else if (itemHasData == existHasData && [item.modificationDate compare:existing.modificationDate] == NSOrderedDescending) {
                            uniqueDirs[dedupKey] = item;
                        }
                    }
                }
                [dirs addObjectsFromArray:uniqueDirs.allValues];
            } else {
                // Thử wq_list trực tiếp nếu được cấp quyền
                wq_grant(targetPath);
                NSArray<NSString *> *filenames = wq_list(targetPath, nil);
                if (filenames.count > 0) {
                    NSMutableDictionary<NSString *, FileItem *> *fallbackUnique = [NSMutableDictionary dictionary];
                    for (NSString *name in filenames) {
                        if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) continue;
                        NSString *full = [targetPath stringByAppendingPathComponent:name];
                        FileItem *item = [[FileItem alloc] init];
                        item.name = name;
                        item.fullPath = full;
                        item.isDirectory = YES;
                        item.containerLabel = wq_container_label(full);
                        item.modificationDate = [NSDate date];
                        
                        NSString *k = item.containerLabel.length ? item.containerLabel.lowercaseString : full;
                        if (!fallbackUnique[k]) {
                            fallbackUnique[k] = item;
                        }
                    }
                    [dirs addObjectsFromArray:fallbackUnique.allValues];
                } else {
                    err = LOC(@"Không tìm thấy container hoặc đang nạp danh sách trong nền. Vui lòng kéo xuống để làm mới.",
                              @"No containers found or list is loading. Please pull down to refresh.");
                }
            }
        }
        // TRƯỜNG HỢP 5: Thư mục bình thường hoặc container cụ thể (Documents, Library, Subfolders, v.v.)
        else {
            wq_grant(targetPath);
            NSArray<NSString *> *filenames = wq_list(targetPath, &err);
            if (filenames) {
                for (NSString *name in filenames) {
                    if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) continue;
                    
                    NSString *full = [targetPath stringByAppendingPathComponent:name];
                    struct stat st;
                    memset(&st, 0, sizeof(st));
                    
                    FileItem *item = [[FileItem alloc] init];
                    item.name = name;
                    item.fullPath = full;
                    item.containerLabel = wq_container_label(full);
                    
                    if (wq_stat(full, &st)) {
                        item.isDirectory = S_ISDIR(st.st_mode);
                        item.size = (unsigned long long)st.st_size;
                        item.modificationDate = [NSDate dateWithTimeIntervalSince1970:st.st_mtime];
                    } else {
                        item.isDirectory = NO;
                        item.size = 0;
                        item.modificationDate = [NSDate date];
                    }
                    
                    if (item.isDirectory) {
                        [dirs addObject:item];
                    } else {
                        [files addObject:item];
                    }
                }
            }
        }
        
        // Sắp xếp danh mục
        NSComparator comp = ^NSComparisonResult(FileItem *obj1, FileItem *obj2) {
            return [obj1.name localizedStandardCompare:obj2.name];
        };
        [dirs sortUsingComparator:comp];
        [files sortUsingComparator:comp];
        
        NSMutableArray<FileItem *> *combined = [NSMutableArray arrayWithCapacity:dirs.count + files.count];
        [combined addObjectsFromArray:dirs];
        [combined addObjectsFromArray:files];
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            self.navigationItem.titleView = nil;
            self.navigationItem.title = self.displayTitle;
            [self.refreshControl endRefreshing];
            
            self.allItems = [combined copy];
            if (combined.count > 0) {
                [[PreloadManager sharedManager] setCachedItems:combined forPath:normPath];
            }
            
            [self updateFilteredItems];
            
            if (err && self.allItems.count == 0) {
                NSString *displayErr = err;
                if ([displayErr containsString:@"permission to view it"] || [displayErr containsString:@"Operation not permitted"] || [displayErr containsString:@"couldn't be opened"]) {
                    displayErr = LOC(@"Phân vùng này bị giới hạn quyền truy cập bởi Sandbox của iOS.",
                                     @"Access to this partition is restricted by the iOS Sandbox.");
                }
                self.emptyLabel.text = [NSString stringWithFormat:@"%@\n\n%@", LOC(@"Không thể truy cập", @"Access Denied"), displayErr];
                self.emptyLabel.hidden = NO;
            } else {
                self.emptyLabel.text = LOC(@"Thư mục trống\nNhấn nút (+) để tạo mới hoặc nhập tệp từ bên ngoài", @"Empty folder\nTap (+) to create or import external files");
                self.emptyLabel.hidden = (self.allItems.count > 0);
            }
            
            [self.tableView reloadData];
        });
    });
}

static BOOL wq_item_container_has_data(NSString *containerPath) {
    if (!containerPath.length) return NO;
    NSString *doc = [containerPath stringByAppendingPathComponent:@"Documents"];
    struct stat st;
    if (lstat(doc.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) return YES;
    NSString *lib = [containerPath stringByAppendingPathComponent:@"Library"];
    if (lstat(lib.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) return YES;
    return NO;
}

#pragma mark - Search Filtering

- (BOOL)isSearching {
    return self.searchController.isActive && self.searchController.searchBar.text.length > 0;
}

- (void)updateFilteredItems {
    if ([self isSearching]) {
        NSString *searchText = self.searchController.searchBar.text;
        NSPredicate *pred = [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR appName CONTAINS[cd] %@ OR bundleID CONTAINS[cd] %@ OR containerLabel CONTAINS[cd] %@", searchText, searchText, searchText, searchText];
        NSArray<FileItem *> *matched = [self.allItems filteredArrayUsingPredicate:pred];
        
        // Khử trùng lặp tuyệt đối trong kết quả tìm kiếm: Mỗi app / bundleID chỉ xuất hiện đúng 1 lần duy nhất
        if ([self isApplicationPartition]) {
            NSMutableDictionary<NSString *, FileItem *> *dedupSearch = [NSMutableDictionary dictionary];
            for (FileItem *it in matched) {
                NSString *k = it.bundleID.length ? it.bundleID.lowercaseString : (it.appName.length ? it.appName.lowercaseString : it.fullPath);
                FileItem *exist = dedupSearch[k];
                if (!exist) {
                    dedupSearch[k] = it;
                } else {
                    BOOL itHasData = wq_item_container_has_data(it.fullPath);
                    BOOL exHasData = wq_item_container_has_data(exist.fullPath);
                    if (itHasData && !exHasData) {
                        dedupSearch[k] = it;
                    } else if (itHasData == exHasData && [it.modificationDate compare:exist.modificationDate] == NSOrderedDescending) {
                        dedupSearch[k] = it;
                    }
                }
            }
            self.filteredItems = dedupSearch.allValues;
        } else {
            self.filteredItems = matched;
        }
    } else {
        self.filteredItems = self.allItems;
    }
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self updateFilteredItems];
    [self.tableView reloadData];
}

#pragma mark - Table View Data Source

- (BOOL)isApplicationPartition {
    NSString *norm = [self standardizedNormalizedPath:self.currentPath];
    return [norm isEqualToString:@"/private/var/mobile/Containers/Data/Application"] ||
           [norm isEqualToString:@"/private/var/mobile/Containers/Data/PluginKitPlugin"];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row < self.filteredItems.count) {
        FileItem *item = self.filteredItems[indexPath.row];
        if ([self isApplicationPartition] || item.isAppContainer) {
            return 68.0;
        }
    }
    return 60.0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredItems.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    FileItem *item = self.filteredItems[indexPath.row];
    
    // Nếu là phân vùng Ứng dụng hoặc mục là App Container: hiển thị giao diện chuyên dụng có ICON | Tên app / Bundle ID | nút (i)
    if ([self isApplicationPartition] || item.isAppContainer) {
        static NSString *AppCellId = @"ApplicationItemCell";
        ApplicationItemCell *cell = [tableView dequeueReusableCellWithIdentifier:AppCellId];
        if (!cell) {
            cell = [[ApplicationItemCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:AppCellId];
        }
        [cell configureWithItem:item];
        
        __weak typeof(self) weakSelf = self;
        cell.onInfoTapped = ^{
            [weakSelf showAppDetailInfo:item];
        };
        return cell;
    }
    
    static NSString *CellIdentifier = @"FileItemCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellIdentifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:CellIdentifier];
        cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }
    
    cell.textLabel.text = item.name;
    
    static NSByteCountFormatter *byteFormatter;
    static NSDateFormatter *dateFormatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        byteFormatter = [[NSByteCountFormatter alloc] init];
        byteFormatter.countStyle = NSByteCountFormatterCountStyleFile;
        dateFormatter = [[NSDateFormatter alloc] init];
        dateFormatter.dateFormat = @"dd/MM/yyyy HH:mm";
    });
    
    NSString *dateStr = item.modificationDate ? [dateFormatter stringFromDate:item.modificationDate] : @"";
    
    if (item.isDirectory) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if (item.containerLabel.length > 0) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@", item.containerLabel, dateStr];
        } else {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@", LOC(@"Thư mục", @"Folder"), dateStr];
        }
        cell.imageView.image = [UIImage systemImageNamed:@"folder.fill"];
        cell.imageView.tintColor = [UIColor systemBlueColor];
    } else {
        cell.accessoryType = UITableViewCellAccessoryNone;
        NSString *sizeStr = [byteFormatter stringFromByteCount:item.size];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  •  %@", sizeStr, dateStr];
        
        NSString *ext = item.name.pathExtension.lowercaseString;
        if ([ext isEqualToString:@"plist"]) {
            cell.imageView.image = [UIImage systemImageNamed:@"doc.badge.gearshape.fill"];
            cell.imageView.tintColor = [UIColor systemIndigoColor];
        } else if ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) {
            cell.imageView.image = [UIImage systemImageNamed:@"photo.fill"];
            cell.imageView.tintColor = [UIColor systemPinkColor];
        } else if ([ext isEqualToString:@"txt"] || [ext isEqualToString:@"log"] || [ext isEqualToString:@"json"] || [ext isEqualToString:@"strings"]) {
            cell.imageView.image = [UIImage systemImageNamed:@"doc.plaintext.fill"];
            cell.imageView.tintColor = [UIColor systemTealColor];
        } else {
            cell.imageView.image = [UIImage systemImageNamed:@"doc.fill"];
            cell.imageView.tintColor = [UIColor secondaryLabelColor];
        }
    }
    
    return cell;
}

#pragma mark - Table View Delegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    
    FileItem *item = self.filteredItems[indexPath.row];
    
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    if (item.isDirectory) {
        if (![[ScopeManager sharedManager] isPathAllowed:item.fullPath]) {
            [self showScopeErrorAndExit];
            return;
        }
        NSString *nextTitle = item.appName.length ? item.appName : item.name;
        FileBrowserController *subBrowser = [[FileBrowserController alloc] initWithPath:item.fullPath title:nextTitle];
        [self.navigationController pushViewController:subBrowser animated:YES];
    } else {
        if ([item.name.pathExtension.lowercaseString isEqualToString:@"zip"]) {
            UIAlertController *zipSheet = [UIAlertController alertControllerWithTitle:item.name
                                                                              message:LOC(@"Chọn thao tác đối với tệp nén ZIP:", @"Choose action for ZIP archive:")
                                                                       preferredStyle:UIAlertControllerStyleActionSheet];
            [zipSheet addAction:[UIAlertAction actionWithTitle:LOC(@"Cài đặt làm Gói Patch (<bundleID>/Documents/...)", @"Install as Patch Package")
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction * _Nonnull action) {
                PatchManagerController *patchVC = [[PatchManagerController alloc] init];
                self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
                [self.navigationController pushViewController:patchVC animated:YES];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [patchVC importAndInstallZipFileAtPath:item.fullPath];
                });
            }]];
            [zipSheet addAction:[UIAlertAction actionWithTitle:LOC(@"Giải nén tại đây", @"Extract Here")
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction * _Nonnull action) {
                [self extractZipItem:item];
            }]];
            [zipSheet addAction:[UIAlertAction actionWithTitle:LOC(@"Xem tệp (Trình xem)", @"View File")
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction * _Nonnull action) {
                FileViewerController *viewer = [[FileViewerController alloc] initWithFilePath:item.fullPath];
                [self.navigationController pushViewController:viewer animated:YES];
            }]];
            [zipSheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
            if (zipSheet.popoverPresentationController) {
                zipSheet.popoverPresentationController.sourceView = cell ?: tableView;
                zipSheet.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
            }
            [self presentViewController:zipSheet animated:YES completion:nil];
            return;
        }
        FileViewerController *viewer = [[FileViewerController alloc] initWithFilePath:item.fullPath];
        [self.navigationController pushViewController:viewer animated:YES];
    }
}

#pragma mark - App Container Detail Info Modal

- (void)showAppDetailInfo:(FileItem *)item {
    NSString *title = item.appName.length ? item.appName : item.name;
    
    static NSDateFormatter *df = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"dd/MM/yyyy HH:mm:ss";
    });
    NSString *modDate = item.modificationDate ? [df stringFromDate:item.modificationDate] : LOC(@"Không rõ", @"Unknown");
    
    NSMutableString *info = [NSMutableString string];
    [info appendFormat:@"%@: %@\n", LOC(@"Tên ứng dụng", @"App Name"), title];
    if (item.bundleID.length) {
        [info appendFormat:@"%@: %@\n", LOC(@"Bundle ID", @"Bundle ID"), item.bundleID];
    }
    if (item.uuid.length) {
        [info appendFormat:@"%@: %@\n", LOC(@"UUID Container", @"Container UUID"), item.uuid];
    }
    [info appendFormat:@"\n%@:\n%@\n", LOC(@"Đường dẫn dữ liệu (Data)", @"Data Container Path"), item.fullPath];
    if (item.bundlePath.length) {
        [info appendFormat:@"\n%@:\n%@\n", LOC(@"Đường dẫn Gói (.app)", @"App Bundle Path"), item.bundlePath];
    }
    [info appendFormat:@"\n%@: %@", LOC(@"Thời gian cập nhật", @"Last Modified"), modDate];
    
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:info
                                                            preferredStyle:UIAlertControllerStyleAlert];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Mở Thư mục Container", @"Open Container Folder")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
        FileBrowserController *subBrowser = [[FileBrowserController alloc] initWithPath:item.fullPath title:title];
        [self.navigationController pushViewController:subBrowser animated:YES];
    }]];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Lưu vào Thư viện nội bộ", @"Save to App Documents")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [self quickSaveItemToAppDocuments:item];
    }]];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Sao chép Thư mục", @"Copy Folder")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [self copyItem:item];
    }]];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Sao chép Đường dẫn", @"Copy Path")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [UIPasteboard generalPasteboard].string = item.fullPath;
        [self showToastMessage:LOC(@"Đã sao chép đường dẫn!", @"Path copied!")];
    }]];
    
    if (item.bundleID.length) {
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Sao chép Bundle ID", @"Copy Bundle ID")
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            [UIPasteboard generalPasteboard].string = item.bundleID;
            [self showToastMessage:LOC(@"Đã sao chép Bundle ID!", @"Bundle ID copied!")];
        }]];
    }
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Close")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showToastMessage:(NSString *)msg {
    UIAlertController *toast = [UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:toast animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [toast dismissViewControllerAnimated:YES completion:nil];
        });
    }];
}

#pragma mark - Recursive Item Deletion

static BOOL wq_delete_item_recursive(NSString *path, NSString **errorText) {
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
    
    // Nếu là tệp tin thông thường hoặc symlink, xóa trực tiếp
    if (!S_ISDIR(st.st_mode)) {
        if (unlink(path.fileSystemRepresentation) == 0) return YES;
        return wq_delete(path, errorText);
    }
    
    // Nếu là thư mục:
    // Thử xóa nhanh (trường hợp thư mục rỗng)
    if (rmdir(path.fileSystemRepresentation) == 0 || wq_delete(path, nil)) {
        return YES;
    }
    
    // Dọn sạch toàn bộ nội dung bên trong trước bằng wq_purge_contents
    unsigned long long freed = 0;
    wq_purge_contents(path, &freed);
    
    // Quét đệ quy dọn các tệp tin / thư mục con còn sót lại (nếu có)
    NSString *subErr = nil;
    NSArray<NSString *> *children = wq_list(path, &subErr);
    if (!children) {
        children = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:nil];
    }
    if (children.count > 0) {
        for (NSString *sub in children) {
            if ([sub isEqualToString:@"."] || [sub isEqualToString:@".."]) continue;
            NSString *subPath = [path stringByAppendingPathComponent:sub];
            wq_delete_item_recursive(subPath, nil);
        }
    }
    
    // Xóa chính thư mục đó sau khi đã được dọn sạch hoàn toàn
    if (rmdir(path.fileSystemRepresentation) == 0) return YES;
    if ([[NSFileManager defaultManager] removeItemAtPath:path error:nil]) return YES;
    return wq_delete(path, errorText);
}

- (void)confirmDeleteItem:(FileItem *)item {
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:LOC(@"Xác nhận Xóa", @"Confirm Deletion")
                                                                     message:[NSString stringWithFormat:LOC(@"Bạn có chắc chắn muốn xóa '%@' và toàn bộ nội dung bên trong không?",
                                                                                                            @"Are you sure you want to delete '%@' and all its contents?"), item.name]
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
    
    [confirm addAction:[UIAlertAction actionWithTitle:LOC(@"Xóa", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [self showLoadingViewWithTitle:LOC(@"Đang xóa...", @"Deleting...")
                                status:[NSString stringWithFormat:LOC(@"Đang dọn sạch và xóa: %@", @"Cleaning and removing: %@"), item.name]];
        
        NSString *targetFullPath = item.fullPath;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *err = nil;
            BOOL ok = wq_delete_item_recursive(targetFullPath, &err);
            
            dispatch_async(dispatch_get_main_queue(), ^{
                [self hideLoadingView];
                
                if (!ok) {
                    UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:LOC(@"Xóa Thất bại", @"Deletion Failed")
                                                                                      message:err ?: LOC(@"Không rõ nguyên nhân", @"Unknown error")
                                                                               preferredStyle:UIAlertControllerStyleAlert];
                    [errAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                    [self presentViewController:errAlert animated:YES completion:nil];
                } else {
                    // Xóa khỏi cache và tải lại danh sách
                    NSString *normPath = [self standardizedNormalizedPath:self.currentPath];
                    [[PreloadManager sharedManager] clearCacheForPath:normPath];
                    [self loadDirectoryContents];
                }
            });
        });
    }]];
    
    [confirm addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)shareItemDirectly:(FileItem *)item fromSourceView:(UIView *)sourceView {
    if (!item.fullPath.length || item.isDirectory) return;
    
    [self showLoadingViewWithTitle:LOC(@"Đang chuẩn bị chia sẻ...", @"Preparing to share...")
                            status:item.name];
    
    NSString *sourcePath = [item.fullPath copy];
    NSString *fileName = item.name.length ? item.name : [sourcePath lastPathComponent];
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        wq_grant(sourcePath);
        
        NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"SharedFiles"];
        [[NSFileManager defaultManager] createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *tmpFile = [tmpDir stringByAppendingPathComponent:fileName];
        
        unlink(tmpFile.fileSystemRepresentation);
        
        int inFd = wq_open_for_reading(sourcePath);
        if (inFd < 0) {
            inFd = open(sourcePath.fileSystemRepresentation, O_RDONLY);
        }
        
        BOOL success = NO;
        NSString *errorMessage = nil;
        
        if (inFd >= 0) {
            int outFd = open(tmpFile.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (outFd >= 0) {
                const size_t chunkSize = 1024 * 1024; // 1 MB streaming chunk
                uint8_t *buf = malloc(chunkSize);
                if (buf) {
                    success = YES;
                    while (YES) {
                        ssize_t n = read(inFd, buf, chunkSize);
                        if (n < 0) {
                            if (errno == EINTR) continue;
                            success = NO;
                            errorMessage = [NSString stringWithUTF8String:strerror(errno)];
                            break;
                        }
                        if (n == 0) break; // Truyền xong toàn bộ dữ liệu
                        
                        ssize_t written = 0;
                        while (written < n) {
                            ssize_t w = write(outFd, buf + written, (size_t)(n - written));
                            if (w < 0) {
                                if (errno == EINTR) continue;
                                success = NO;
                                errorMessage = [NSString stringWithUTF8String:strerror(errno)];
                                break;
                            }
                            written += w;
                        }
                        if (!success) break;
                    }
                    free(buf);
                } else {
                    errorMessage = @"Out of memory";
                }
                fsync(outFd);
                close(outFd);
            } else {
                errorMessage = [NSString stringWithUTF8String:strerror(errno)];
            }
            close(inFd);
        } else {
            errorMessage = [NSString stringWithUTF8String:strerror(errno)];
        }
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            
            if (!success) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Lỗi Chia sẻ", @"Share Failed")
                                                                               message:[NSString stringWithFormat:LOC(@"Không thể trích xuất toàn bộ tệp tin để chia sẻ:\n%@", @"Could not extract the full file to share:\n%@"), errorMessage ?: LOC(@"Không rõ nguyên nhân", @"Unknown error")]
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                return;
            }
            
            NSURL *fileURL = [NSURL fileURLWithPath:tmpFile];
            UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL]
                                                                                   applicationActivities:nil];
            activity.completionWithItemsHandler = ^(UIActivityType _Nullable activityType, BOOL completed, NSArray * _Nullable returnedItems, NSError * _Nullable activityError) {
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
                    unlink(tmpFile.fileSystemRepresentation);
                });
            };
            
            if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
                activity.popoverPresentationController.sourceView = sourceView ?: self.view;
                activity.popoverPresentationController.sourceRect = sourceView ? sourceView.bounds : CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 0, 0);
            }
            
            [self presentViewController:activity animated:YES completion:nil];
        });
    });
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) {
        FileItem *item = self.filteredItems[indexPath.row];
        
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:LOC(@"Xác nhận Xóa", @"Confirm Deletion")
                                                                         message:[NSString stringWithFormat:LOC(@"Bạn có chắc chắn muốn xóa '%@' và toàn bộ nội dung bên trong không?",
                                                                                                                @"Are you sure you want to delete '%@' and all its contents?"), item.name]
                                                                  preferredStyle:UIAlertControllerStyleActionSheet];
        
        [confirm addAction:[UIAlertAction actionWithTitle:LOC(@"Xóa", @"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [self showLoadingViewWithTitle:LOC(@"Đang xóa...", @"Deleting...")
                                    status:[NSString stringWithFormat:LOC(@"Đang dọn sạch và xóa: %@", @"Cleaning and removing: %@"), item.name]];
            
            NSString *targetFullPath = item.fullPath;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *err = nil;
                BOOL ok = wq_delete_item_recursive(targetFullPath, &err);
                
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self hideLoadingView];
                    
                    if (!ok) {
                        UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:LOC(@"Xóa Thất bại", @"Deletion Failed")
                                                                                          message:err ?: LOC(@"Không rõ nguyên nhân", @"Unknown error")
                                                                                   preferredStyle:UIAlertControllerStyleAlert];
                        [errAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                        [self presentViewController:errAlert animated:YES completion:nil];
                    } else {
                        // Xóa khỏi cache và tải lại danh sách
                        NSString *normPath = [self standardizedNormalizedPath:self.currentPath];
                        [[PreloadManager sharedManager] clearCacheForPath:normPath];
                        [self loadDirectoryContents];
                    }
                });
            });
        }]];
        
        [confirm addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:confirm animated:YES completion:nil];
    }
}

#pragma mark - Clipboard & File Operation Helpers

static NSString *unique_destination_path(NSString *dir, NSString *filename) {
    NSString *dest = [dir stringByAppendingPathComponent:filename];
    struct stat st;
    if (lstat(dest.fileSystemRepresentation, &st) != 0 && !wq_stat(dest, &st)) {
        return dest;
    }
    
    NSString *base = [filename stringByDeletingPathExtension];
    NSString *ext = [filename pathExtension];
    
    int counter = 1;
    while (YES) {
        NSString *newName;
        if (ext.length > 0) {
            newName = [NSString stringWithFormat:@"%@ (%d).%@", base, counter, ext];
        } else {
            newName = [NSString stringWithFormat:@"%@ (%d)", base, counter];
        }
        NSString *tryPath = [dir stringByAppendingPathComponent:newName];
        if (lstat(tryPath.fileSystemRepresentation, &st) != 0 && !wq_stat(tryPath, &st)) {
            return tryPath;
        }
        counter++;
        if (counter > 1000) {
            return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@_%lu", filename, (unsigned long)[[NSDate date] timeIntervalSince1970]]];
        }
    }
}

- (void)copyItem:(FileItem *)item {
    if (!item.fullPath.length) return;
    [[SFClipboard sharedClipboard] copyItemAtPath:item.fullPath name:item.name isDirectory:item.isDirectory];
    [self showToastMessage:[NSString stringWithFormat:LOC(@"Đã sao chép '%@' vào khay nhớ tạm", @"Copied '%@' to clipboard"), item.name]];
}

- (void)cutItem:(FileItem *)item {
    if (!item.fullPath.length) return;
    [[SFClipboard sharedClipboard] cutItemAtPath:item.fullPath name:item.name isDirectory:item.isDirectory];
    [self showToastMessage:[NSString stringWithFormat:LOC(@"Đã chọn di chuyển '%@'. Hãy chuyển đến thư mục muốn dán.", @"Selected '%@' to move. Go to destination folder to paste."), item.name]];
}

- (void)quickSaveItemToAppDocuments:(FileItem *)item {
    if (!item.fullPath.length) return;
    
    NSString *docsPath = [ScopeManager appDocumentsPath];
    NSString *destPath = unique_destination_path(docsPath, item.name);
    
    [self showLoadingViewWithTitle:LOC(@"Đang chuyển vào Thư viện nội bộ...", @"Saving to App Documents...")
                            status:item.name];
    
    NSString *sourcePath = [item.fullPath copy];
    NSString *itemName = [item.name copy];
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = [ScopeManager copyItemAtPath:sourcePath toPath:destPath error:&err];
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            if (!ok) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Lỗi Chuyển Tệp", @"Transfer Failed")
                                                                               message:err ?: LOC(@"Không thể chuyển tệp vào Thư viện nội bộ", @"Could not transfer to App Documents")
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            } else {
                [self showToastMessage:[NSString stringWithFormat:LOC(@"Đã lưu thành công '%@' vào Thư viện nội bộ!", @"Successfully saved '%@' to App Documents!"), itemName]];
            }
        });
    });
}

- (void)promptRenameItem:(FileItem *)item {
    if (!item.fullPath.length) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Đổi Tên", @"Rename")
                                                                   message:[NSString stringWithFormat:LOC(@"Nhập tên mới cho '%@':", @"Enter new name for '%@':"), item.name]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.text = item.name;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Lưu", @"Save") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *newName = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!newName.length || [newName isEqualToString:item.name]) return;
        
        NSString *err = nil;
        if ([ScopeManager renameItemAtPath:item.fullPath newName:newName error:&err]) {
            [self showToastMessage:LOC(@"Đã đổi tên thành công!", @"Renamed successfully!")];
            [self loadDirectoryContentsManual];
        } else {
            UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:LOC(@"Đổi Tên Thất Bại", @"Rename Failed")
                                                                             message:err ?: LOC(@"Không thể đổi tên tệp/thư mục", @"Could not rename item")
                                                                      preferredStyle:UIAlertControllerStyleAlert];
            [errAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:errAlert animated:YES completion:nil];
        }
    }]];
    
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)compressItemToZip:(FileItem *)item {
    if (!item.fullPath.length) return;
    NSString *parentDir = [item.fullPath stringByDeletingLastPathComponent];
    NSString *baseName = item.name;
    if (!item.isDirectory && [baseName.pathExtension.lowercaseString isEqualToString:@"zip"]) {
        [self showToastMessage:LOC(@"Tệp này đã là định dạng ZIP", @"File is already a ZIP archive")];
        return;
    }
    
    NSString *zipName = [NSString stringWithFormat:@"%@.zip", baseName];
    NSString *destZipPath = [parentDir stringByAppendingPathComponent:zipName];
    
    int counter = 1;
    while ([[NSFileManager defaultManager] fileExistsAtPath:destZipPath]) {
        zipName = [NSString stringWithFormat:@"%@_%d.zip", baseName, counter++];
        destZipPath = [parentDir stringByAppendingPathComponent:zipName];
    }
    
    [self showLoadingViewWithTitle:LOC(@"Đang đóng gói ZIP...", @"Compressing to ZIP...") status:item.name];
    
    NSString *srcPath = [item.fullPath copy];
    NSString *finalZipPath = [destZipPath copy];
    NSString *finalZipName = [zipName copy];
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = [ScopeManager zipItemAtPath:srcPath toZipPath:finalZipPath error:&err];
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            if (ok) {
                [self showToastMessage:[NSString stringWithFormat:LOC(@"Đã tạo '%@' thành công!", @"Created '%@' successfully!"), finalZipName]];
                [self loadDirectoryContentsManual];
            } else {
                UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:LOC(@"Đóng Gói ZIP Thất Bại", @"Compression Failed")
                                                                                 message:err ?: LOC(@"Không thể tạo tệp ZIP", @"Could not create ZIP file")
                                                                          preferredStyle:UIAlertControllerStyleAlert];
                [errAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:errAlert animated:YES completion:nil];
            }
        });
    });
}

- (void)extractZipItem:(FileItem *)item {
    if (!item.fullPath.length) return;
    NSString *parentDir = [item.fullPath stringByDeletingLastPathComponent];
    
    [self showLoadingViewWithTitle:LOC(@"Đang giải nén ZIP...", @"Extracting ZIP...") status:item.name];
    
    NSString *srcPath = [item.fullPath copy];
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = [ScopeManager unzipFileAtPath:srcPath toDirectory:parentDir error:&err];
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            if (ok) {
                [self showToastMessage:LOC(@"Đã giải nén thành công!", @"Extracted successfully!")];
                [self loadDirectoryContentsManual];
            } else {
                UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:LOC(@"Giải Nén Thất Bại", @"Extraction Failed")
                                                                                 message:err ?: LOC(@"Không thể giải nén tệp ZIP", @"Could not extract ZIP file")
                                                                          preferredStyle:UIAlertControllerStyleAlert];
                [errAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:errAlert animated:YES completion:nil];
            }
        });
    });
}

- (void)pasteClipboardItem {
    SFClipboardItem *clip = [SFClipboard sharedClipboard].currentItem;
    if (!clip || !clip.sourcePath.length) {
        [self showToastMessage:LOC(@"Khay nhớ tạm trống", @"Clipboard is empty")];
        return;
    }
    
    NSString *destDir = self.currentPath;
    NSString *destPath = unique_destination_path(destDir, clip.name);
    
    NSString *title = clip.isCut ? LOC(@"Đang di chuyển...", @"Moving...") : LOC(@"Đang sao chép...", @"Copying...");
    [self showLoadingViewWithTitle:title status:clip.name];
    
    NSString *srcPath = [clip.sourcePath copy];
    NSString *name = [clip.name copy];
    BOOL isCut = clip.isCut;
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = NO;
        if (isCut) {
            ok = [ScopeManager moveItemAtPath:srcPath toPath:destPath error:&err];
            if (ok) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[SFClipboard sharedClipboard] clear];
                });
            }
        } else {
            ok = [ScopeManager copyItemAtPath:srcPath toPath:destPath error:&err];
        }
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            if (!ok) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Lỗi Dán Tệp", @"Paste Failed")
                                                                               message:err ?: LOC(@"Không thể dán đối tượng", @"Could not paste item")
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            } else {
                NSString *normPath = [self standardizedNormalizedPath:self.currentPath];
                [[PreloadManager sharedManager] clearCacheForPath:normPath];
                [self loadDirectoryContents];
                
                NSString *successMsg = isCut ? [NSString stringWithFormat:LOC(@"Đã di chuyển '%@' thành công!", @"Successfully moved '%@'!"), name]
                                             : [NSString stringWithFormat:LOC(@"Đã sao chép '%@' thành công!", @"Successfully copied '%@'!"), name];
                [self showToastMessage:successMsg];
            }
        });
    });
}

#pragma mark - Swipe & Context Menu Actions

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath API_AVAILABLE(ios(11.0)) {
    FileItem *item = self.filteredItems[indexPath.row];
    
    UIContextualAction *deleteAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                               title:LOC(@"Xóa", @"Delete")
                                                                             handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
        [self confirmDeleteItem:item];
        completionHandler(YES);
    }];
    deleteAction.image = [UIImage systemImageNamed:@"trash"];
    
    UIContextualAction *cutAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                            title:LOC(@"Di chuyển", @"Move/Cut")
                                                                          handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
        [self cutItem:item];
        completionHandler(YES);
    }];
    cutAction.backgroundColor = [UIColor systemOrangeColor];
    cutAction.image = [UIImage systemImageNamed:@"arrow.right.doc.on.clipboard"];
    
    NSMutableArray *actions = [NSMutableArray arrayWithObjects:deleteAction, cutAction, nil];
    
    if (!item.isDirectory) {
        UIContextualAction *shareAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                                  title:LOC(@"Chia sẻ", @"Share")
                                                                                handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self shareItemDirectly:item fromSourceView:sourceView];
            completionHandler(YES);
        }];
        shareAction.backgroundColor = [UIColor systemIndigoColor];
        shareAction.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
        [actions addObject:shareAction];
    }
    
    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:actions];
    config.performsFirstActionWithFullSwipe = NO;
    return config;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath API_AVAILABLE(ios(11.0)) {
    FileItem *item = self.filteredItems[indexPath.row];
    
    UIContextualAction *renameAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                               title:LOC(@"Đổi tên", @"Rename")
                                                                             handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
        [self promptRenameItem:item];
        completionHandler(YES);
    }];
    renameAction.backgroundColor = [UIColor systemIndigoColor];
    renameAction.image = [UIImage systemImageNamed:@"pencil"];
    
    UIContextualAction *copyAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                             title:LOC(@"Sao chép", @"Copy")
                                                                           handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
        [self copyItem:item];
        completionHandler(YES);
    }];
    copyAction.backgroundColor = [UIColor systemBlueColor];
    copyAction.image = [UIImage systemImageNamed:@"doc.on.doc"];
    
    UIContextualAction *quickSaveAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                                  title:LOC(@"Lưu nội bộ", @"Save Internal")
                                                                                handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
        [self quickSaveItemToAppDocuments:item];
        completionHandler(YES);
    }];
    quickSaveAction.backgroundColor = [UIColor systemTealColor];
    quickSaveAction.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
    
    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[quickSaveAction, copyAction, renameAction]];
    config.performsFirstActionWithFullSwipe = NO;
    return config;
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    if (indexPath.row >= self.filteredItems.count) return nil;
    FileItem *item = self.filteredItems[indexPath.row];
    
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggestedActions) {
        NSMutableArray<UIMenuElement *> *menuActions = [NSMutableArray array];
        
        // 1. Đổi tên
        [menuActions addObject:[UIAction actionWithTitle:LOC(@"Đổi tên", @"Rename")
                                                   image:[UIImage systemImageNamed:@"pencil"]
                                              identifier:nil
                                                 handler:^(__kindof UIAction * _Nonnull action) {
            [self promptRenameItem:item];
        }]];
        
        // 2. Nén thành file ZIP
        [menuActions addObject:[UIAction actionWithTitle:LOC(@"Nén thành file ZIP", @"Compress to ZIP")
                                                   image:[UIImage systemImageNamed:@"archivebox"]
                                              identifier:nil
                                                 handler:^(__kindof UIAction * _Nonnull action) {
            [self compressItemToZip:item];
        }]];
        
        // 3. Nếu là file .zip: Giải nén tại đây & Cài đặt Gói Patch
        if (!item.isDirectory && [item.name.pathExtension.lowercaseString isEqualToString:@"zip"]) {
            [menuActions addObject:[UIAction actionWithTitle:LOC(@"Giải nén tại đây", @"Extract Here")
                                                       image:[UIImage systemImageNamed:@"arrow.up.bin"]
                                                  identifier:nil
                                                     handler:^(__kindof UIAction * _Nonnull action) {
                [self extractZipItem:item];
            }]];
            
            [menuActions addObject:[UIAction actionWithTitle:LOC(@"Cài đặt Gói Patch (<bundleID>/Documents/...)", @"Install as Patch Package")
                                                       image:[UIImage systemImageNamed:@"shippingbox.fill"]
                                                  identifier:nil
                                                     handler:^(__kindof UIAction * _Nonnull action) {
                PatchManagerController *patchVC = [[PatchManagerController alloc] init];
                self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
                [self.navigationController pushViewController:patchVC animated:YES];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [patchVC importAndInstallZipFileAtPath:item.fullPath];
                });
            }]];
        }
        
        // 4. Chuyển nhanh vào Thư viện nội bộ
        [menuActions addObject:[UIAction actionWithTitle:LOC(@"Lưu vào Thư viện nội bộ", @"Save to App Documents")
                                                   image:[UIImage systemImageNamed:@"square.and.arrow.down"]
                                              identifier:nil
                                                 handler:^(__kindof UIAction * _Nonnull action) {
            [self quickSaveItemToAppDocuments:item];
        }]];
        
        // 5. Sao chép
        [menuActions addObject:[UIAction actionWithTitle:LOC(@"Sao chép", @"Copy")
                                                   image:[UIImage systemImageNamed:@"doc.on.doc"]
                                              identifier:nil
                                                 handler:^(__kindof UIAction * _Nonnull action) {
            [self copyItem:item];
        }]];
        
        // 6. Di chuyển (Cut)
        [menuActions addObject:[UIAction actionWithTitle:LOC(@"Di chuyển (Cut)", @"Move (Cut)")
                                                   image:[UIImage systemImageNamed:@"arrow.right.doc.on.clipboard"]
                                              identifier:nil
                                                 handler:^(__kindof UIAction * _Nonnull action) {
            [self cutItem:item];
        }]];
        
        // 7. Chia sẻ (nếu là tệp tin)
        if (!item.isDirectory) {
            [menuActions addObject:[UIAction actionWithTitle:LOC(@"Chia sẻ", @"Share")
                                                       image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                                  identifier:nil
                                                     handler:^(__kindof UIAction * _Nonnull action) {
                UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
                [self shareItemDirectly:item fromSourceView:cell];
            }]];
        }
        
        // 8. Sao chép đường dẫn
        [menuActions addObject:[UIAction actionWithTitle:LOC(@"Sao chép Đường dẫn", @"Copy Path")
                                                   image:[UIImage systemImageNamed:@"link"]
                                              identifier:nil
                                                 handler:^(__kindof UIAction * _Nonnull action) {
            [UIPasteboard generalPasteboard].string = item.fullPath;
            [self showToastMessage:LOC(@"Đã sao chép đường dẫn!", @"Path copied!")];
        }]];
        
        // 9. Xóa (destructive)
        UIAction *delAction = [UIAction actionWithTitle:LOC(@"Xóa", @"Delete")
                                                  image:[UIImage systemImageNamed:@"trash"]
                                             identifier:nil
                                                handler:^(__kindof UIAction * _Nonnull action) {
            [self confirmDeleteItem:item];
        }];
        delAction.attributes = UIMenuElementAttributesDestructive;
        [menuActions addObject:delAction];
        
        return [UIMenu menuWithTitle:item.name children:menuActions];
    }];
}

#pragma mark - Menus & Actions

- (void)showAddMenu {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(@"Tạo Mới, Dán & Nhập Tệp", @"Create, Paste & Import")
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    
    // 1. Nhập tệp từ bên ngoài qua Files app / iCloud
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Nhập tệp từ bên ngoài (Tệp / iCloud)...", @"Import Files (Files / iCloud)...")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [self showDocumentPickerForImport];
    }]];
    
    // 2. Dán tệp từ clipboard
    if ([[SFClipboard sharedClipboard] hasItem]) {
        SFClipboardItem *clip = [SFClipboard sharedClipboard].currentItem;
        NSString *actionTitle = clip.isCut ? [NSString stringWithFormat:LOC(@"Dán: %@ (Di chuyển)", @"Paste: %@ (Move)"), clip.name]
                                           : [NSString stringWithFormat:LOC(@"Dán: %@ (Sao chép)", @"Paste: %@ (Copy)"), clip.name];
        [sheet addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self pasteClipboardItem];
        }]];
    }
    
    // 3. Tạo thư mục mới
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Thư mục mới", @"New Folder") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self promptCreateItemIsDirectory:YES];
    }]];
    
    // 4. Tạo tệp văn bản mới
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Tệp văn bản mới", @"New Text File") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self promptCreateItemIsDirectory:NO];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.barButtonItem = (self.navigationItem.rightBarButtonItems.count > 1)
            ? self.navigationItem.rightBarButtonItems[1]
            : self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showDocumentPickerForImport {
    NSArray<NSString *> *types = @[
        @"public.item",
        @"public.data",
        @"public.content",
        @"public.archive",
        @"public.zip-archive",
        @"com.pkware.zip-archive"
    ];
    
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:types inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    
    if (picker.popoverPresentationController) {
        picker.popoverPresentationController.barButtonItem = (self.navigationItem.rightBarButtonItems.count > 1)
            ? self.navigationItem.rightBarButtonItems[1]
            : self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:picker animated:YES completion:nil];
}

#pragma mark - UIDocumentPickerDelegate

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) return;
    
    [self showLoadingViewWithTitle:LOC(@"Đang Nhập Tệp Tin...", @"Importing Files...")
                            status:[NSString stringWithFormat:LOC(@"Đang sao chép %lu tệp vào thư mục...", @"Copying %lu files into folder..."), (unsigned long)urls.count]];
    
    NSString *destDir = [self.currentPath copy];
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *errors = [NSMutableArray array];
        NSUInteger successCount = [ScopeManager importItemsAtURLs:urls toDirectory:destDir errors:errors];
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingView];
            NSString *normPath = [self standardizedNormalizedPath:self.currentPath];
            [[PreloadManager sharedManager] clearCacheForPath:normPath];
            [self loadDirectoryContentsManual];
            
            if (errors.count > 0 && successCount == 0) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Nhập Tệp Thất Bại", @"Import Failed")
                                                                               message:[errors componentsJoinedByString:@"\n"]
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            } else if (errors.count > 0) {
                NSString *msg = [NSString stringWithFormat:LOC(@"Đã nhập thành công %lu tệp.\nCó %lu tệp gặp lỗi:\n%@", @"Imported %lu files.\n%lu failed:\n%@"),
                                 (unsigned long)successCount, (unsigned long)errors.count, [errors componentsJoinedByString:@"\n"]];
                [self showToastMessage:msg];
            } else {
                [self showToastMessage:[NSString stringWithFormat:LOC(@"Đã nhập thành công %lu tệp vào thư mục!", @"Imported %lu files successfully!"), (unsigned long)successCount]];
            }
        });
    });
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    [self documentPicker:controller didPickDocumentsAtURLs:@[url]];
}

- (void)promptCreateItemIsDirectory:(BOOL)isDir {
    NSString *typeName = isDir ? LOC(@"Thư mục", @"Folder") : LOC(@"Tệp tin", @"File");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:LOC(@"Tạo %@ mới", @"Create New %@"), typeName]
                                                                   message:LOC(@"Nhập tên:", @"Enter name:")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = isDir ? LOC(@"Tên thư mục", @"Folder name") : @"sample.txt";
    }];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Tạo", @"Create") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *name = alert.textFields.firstObject.text;
        if (name.length == 0) return;
        
        NSString *newPath = [self.currentPath stringByAppendingPathComponent:name];
        if (![[ScopeManager sharedManager] isPathAllowed:newPath]) {
            [self showScopeErrorAndExit];
            return;
        }
        
        NSString *err = nil;
        BOOL ok = NO;
        if (isDir) {
            ok = wq_create_dir(newPath, &err);
        } else {
            ok = wq_create_file(newPath, [NSData data], &err);
        }
        
        if (!ok) {
            UIAlertController *errAlert = [UIAlertController alertControllerWithTitle:LOC(@"Lỗi Tạo", @"Creation Failed")
                                                                              message:err ?: LOC(@"Không thể tạo đối tượng", @"Could not create object")
                                                                       preferredStyle:UIAlertControllerStyleAlert];
            [errAlert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:errAlert animated:YES completion:nil];
        } else {
            NSString *normPath = [self standardizedNormalizedPath:self.currentPath];
            [[PreloadManager sharedManager] clearCacheForPath:normPath];
            [self loadDirectoryContents];
        }
    }]];
    
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showMoreMenu {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(@"Tùy chọn Thư mục", @"Folder Options")
                                                                   message:self.currentPath
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Nhập tệp từ bên ngoài...", @"Import External Files...")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [self showDocumentPickerForImport];
    }]];
    
    if ([[SFClipboard sharedClipboard] hasItem]) {
        SFClipboardItem *clip = [SFClipboard sharedClipboard].currentItem;
        NSString *actionTitle = clip.isCut ? [NSString stringWithFormat:LOC(@"Dán tại đây: %@ (Di chuyển)", @"Paste here: %@ (Move)"), clip.name]
                                           : [NSString stringWithFormat:LOC(@"Dán tại đây: %@ (Sao chép)", @"Paste here: %@ (Copy)"), clip.name];
        
        [sheet addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self pasteClipboardItem];
        }]];
        
        [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy khay nhớ tạm", @"Clear Clipboard") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
            [[SFClipboard sharedClipboard] clear];
            [self showToastMessage:LOC(@"Đã xóa khay nhớ tạm", @"Clipboard cleared")];
        }]];
    }
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Nén thư mục này (.zip)", @"Compress this folder (.zip)") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        FileItem *folderItem = [[FileItem alloc] init];
        folderItem.name = self.currentPath.lastPathComponent;
        folderItem.fullPath = self.currentPath;
        folderItem.isDirectory = YES;
        [self compressItemToZip:folderItem];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Sao chép đường dẫn", @"Copy Path") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [UIPasteboard generalPasteboard].string = self.currentPath;
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Làm mới", @"Refresh") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self loadDirectoryContentsManual];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.firstObject;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

@end
