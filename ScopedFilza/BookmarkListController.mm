//
//  BookmarkListController.m
//  ScopedFilza
//

#import "BookmarkListController.h"
#import "ScopeManager.h"
#import "FileBrowserController.h"
#import "FileViewerController.h"
#import "Localization.h"
#import "PreloadManager.h"
#import "WQAccess.h"
#import "Hotd0gShim.h"
#import "mahoa.h"
#import <sys/stat.h>

#pragma mark - Author Hero Cell & Info View Controller

@interface HHNHeroCell : UITableViewCell
@property (nonatomic, strong) UILabel *heroTitle;
@property (nonatomic, strong) UILabel *heroSubtitle;
@property (nonatomic, strong) UIImageView *heroIcon;
@end

@implementation HHNHeroCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        self.selectionStyle = UITableViewCellSelectionStyleDefault;
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

        _heroIcon = [[UIImageView alloc] init];
        _heroIcon.contentMode = UIViewContentModeScaleAspectFit;
        _heroIcon.layer.cornerRadius = 30.0;
        _heroIcon.layer.masksToBounds = YES;
        _heroIcon.clipsToBounds = YES;
        _heroIcon.tintColor = [UIColor systemBlueColor];

        _heroTitle = [[UILabel alloc] init];
        _heroTitle.font = [UIFont systemFontOfSize:19 weight:UIFontWeightBold];
        _heroTitle.textColor = [UIColor labelColor];
        _heroTitle.adjustsFontSizeToFitWidth = YES;
        _heroTitle.minimumScaleFactor = 0.7;
        _heroTitle.numberOfLines = 1;

        _heroSubtitle = [[UILabel alloc] init];
        _heroSubtitle.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        _heroSubtitle.textColor = [UIColor secondaryLabelColor];
        _heroSubtitle.numberOfLines = 2;

        [self.contentView addSubview:_heroIcon];
        [self.contentView addSubview:_heroTitle];
        [self.contentView addSubview:_heroSubtitle];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    const CGFloat pad = 16.0, iconS = 60.0, gap = 14.0;
    
    self.heroIcon.frame = CGRectMake(pad, (CGRectGetHeight(b) - iconS) / 2.0, iconS, iconS);
    
    CGFloat textX = pad + iconS + gap;
    CGFloat textW = CGRectGetWidth(b) - textX - 36.0;
    
    CGSize titleSize = [self.heroTitle sizeThatFits:CGSizeMake(textW, 26)];
    CGSize subSize = [self.heroSubtitle sizeThatFits:CGSizeMake(textW, 40)];
    
    CGFloat totalH = titleSize.height + 4.0 + subSize.height;
    CGFloat startY = (CGRectGetHeight(b) - totalH) / 2.0;
    
    self.heroTitle.frame = CGRectMake(textX, startY, textW, titleSize.height);
    self.heroSubtitle.frame = CGRectMake(textX, startY + titleSize.height + 4.0, textW, subSize.height);
}

@end

static void HHNApplyAuthorAvatar(HHNHeroCell *hero) {
    UIImage *avatar = [UIImage imageNamed:@"author"];
    if (!avatar) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:36 weight:UIImageSymbolWeightRegular];
        avatar = [UIImage systemImageNamed:@"person.crop.circle.fill" withConfiguration:config];
    }
    hero.heroIcon.image = avatar;
    hero.heroIcon.backgroundColor = [UIColor tertiarySystemGroupedBackgroundColor];
    hero.heroIcon.layer.cornerRadius = 30.0;
    hero.heroIcon.layer.borderWidth = 1.0;
    hero.heroIcon.layer.borderColor = [UIColor separatorColor].CGColor;
}

@implementation AuthorInfoController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.title = LOC(@"Thông tin Tác giả", @"Developer Info");
    self.tabBarItem.title = LOC(@"Tác giả", @"Author");
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60.0;
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onLanguageChanged)
                                                 name:kAppLanguageDidChangeNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)onLanguageChanged {
    self.navigationItem.title = LOC(@"Thông tin Tác giả", @"Developer Info");
    self.tabBarItem.title = LOC(@"Tác giả", @"Author");
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return LOC(@"THÔNG TIN TÁC GIẢ (INFO ME)", @"DEVELOPER INFO (INFO ME)");
    if (section == 1) return LOC(@"LIÊN HỆ & MẠNG XÃ HỘI", @"CONTACT & COMMUNITY");
    return LOC(@"HỆ THỐNG & PHÂN QUYỀN", @"SYSTEM & SCOPES");
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        return LOC(@"Ứng dụng chỉ cho phép duyệt và chỉnh sửa trong các phân vùng thư mục được phân quyền cụ thể nhằm đảm bảo an toàn hệ thống iOS.",
                   @"Access is restricted to designated container folders to maintain system integrity.");
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 1;
    if (section == 1) return 2;
    return 3;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0 && indexPath.row == 0) {
        return 88.0;
    }
    return 56.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    // ---- Hero card (own section, own layout) ----
    if (indexPath.section == 0 && indexPath.row == 0) {
        HHNHeroCell *hero = [[HHNHeroCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        HHNApplyAuthorAvatar(hero);
        hero.heroTitle.text = NSSENCRYPT("WeansHHN");
        hero.heroSubtitle.text = LOC(NSSENCRYPT("Tác giả & nhà phát triển • Website"), NSSENCRYPT("Developer • Website"));
        hero.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        hero.selectionStyle = UITableViewCellSelectionStyleDefault;
        return hero;
    }
    
    // ---- Contact & Community ----
    if (indexPath.section == 1) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        
        if (indexPath.row == 0) {
            cell.imageView.image = [UIImage systemImageNamed:@"paperplane.fill"];
            cell.imageView.tintColor = [UIColor systemBlueColor];
            cell.textLabel.text = LOC(NSSENCRYPT("Kênh Telegram"), NSSENCRYPT("Telegram Channel"));
            cell.detailTextLabel.text = NSSENCRYPT("t.me/hhn_ios");
        } else {
            cell.imageView.image = [UIImage systemImageNamed:@"message.badge.filled.fill"];
            cell.imageView.tintColor = [UIColor systemGreenColor];
            cell.textLabel.text = LOC(NSSENCRYPT("Nhắn tin trên Telegram"), NSSENCRYPT("Message on Telegram"));
            cell.detailTextLabel.text = LOC(NSSENCRYPT("Liên hệ trực tiếp • t.me/vaicaunoicokhiennguoithay_doi"), NSSENCRYPT("Direct contact • t.me/vaicaunoicokhiennguoithay_doi"));
        }
        return cell;
    }
    
    // ---- System & Scopes Info ----
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    
    if (indexPath.row == 0) {
        cell.imageView.image = [UIImage systemImageNamed:@"shield.checkerboard"];
        cell.imageView.tintColor = [UIColor systemIndigoColor];
        cell.textLabel.text = LOC(@"App Group", @"App Group");
        cell.detailTextLabel.text = wq_app_group() ?: LOC(@"Không có", @"None");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.row == 1) {
        cell.imageView.image = [UIImage systemImageNamed:@"cpu.fill"];
        cell.imageView.tintColor = [UIColor systemTealColor];
        cell.textLabel.text = LOC(@"Công nghệ lõi", @"Core Engine");
        cell.detailTextLabel.text = NSSENCRYPT("Hotd0g • TrollStore");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.imageView.image = [UIImage systemImageNamed:@"internaldrive.fill"];
        cell.imageView.tintColor = [UIColor systemOrangeColor];
        cell.textLabel.text = LOC(@"Ứng dụng", @"App Version");
        cell.detailTextLabel.text = NSSENCRYPT("Scoped File v1.0");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    
    if (indexPath.section == 0 && indexPath.row == 0) {
        NSURL *url = [NSURL URLWithString:NSSENCRYPT("https://hhnios.io.vn")];
        if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        return;
    }
    
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            NSURL *url = [NSURL URLWithString:NSSENCRYPT("https://t.me/hhn_ios")];
            if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        } else if (indexPath.row == 1) {
            NSURL *url = [NSURL URLWithString:NSSENCRYPT("https://t.me/vaicaunoicokhiennguoithay_doi")];
            if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        }
        return;
    }
    
    if (indexPath.section == 2 && indexPath.row == 0) {
        NSString *group = wq_app_group();
        if (group.length) {
            [UIPasteboard generalPasteboard].string = group;
            UIAlertController *toast = [UIAlertController alertControllerWithTitle:nil
                                                                           message:LOC(@"Đã sao chép App Group!", @"App Group copied!")
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [self presentViewController:toast animated:YES completion:^{
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [toast dismissViewControllerAnimated:YES completion:nil];
                });
            }];
        }
    }
}

@end

@interface BookmarkListController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) UIBarButtonItem *langButton;
@property (nonatomic, strong) UIView *preloadBanner;
@property (nonatomic, strong) UIActivityIndicatorView *bannerSpinner;
@property (nonatomic, strong) UIImageView *bannerIcon;
@property (nonatomic, strong) UILabel *bannerLabel;
@end

@implementation BookmarkListController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.backButtonTitle = @"";
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    if (@available(iOS 14.0, *)) {
        self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    }
    
    // Nút đổi ngôn ngữ (VI / EN)
    self.langButton = [[UIBarButtonItem alloc] initWithTitle:[Localization languageCode]
                                                       style:UIBarButtonItemStylePlain
                                                      target:self
                                                      action:@selector(toggleLanguage)];
    self.langButton.possibleTitles = [NSSet setWithObjects:@"VI", @"EN", nil];
    
    // Nút thêm bookmark tùy chỉnh hoặc nhập tệp vào Thư viện nội bộ
    UIBarButtonItem *addBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                            target:self
                                                                            action:@selector(showAddBookmarkMenu)];
    self.navigationItem.rightBarButtonItems = @[self.langButton, addBtn];
    
    // Nút xem Log chi tiết & chẩn đoán hotd0g
    UIBarButtonItem *logBtn = [[UIBarButtonItem alloc] initWithTitle:@"Log"
                                                               style:UIBarButtonItemStylePlain
                                                              target:self
                                                              action:@selector(showLogViewer)];
    self.navigationItem.leftBarButtonItem = logBtn;
    
    self.tableView.rowHeight = 64.0;
    
    // Refresh control để người dùng có thể quét lại container bất cứ lúc nào
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(handlePullToRefresh) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    
    // Setup Preload Status Header Banner
    [self setupPreloadBanner];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onLanguageChanged)
                                                 name:kAppLanguageDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onPreloadStatusChanged)
                                                 name:kPreloadManagerStatusChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onPreloadFinished)
                                                 name:kPreloadManagerDidFinishNotification
                                               object:nil];
    
    [self updateLocalizedUI];
    [self updatePreloadBannerUI];
}

- (void)setupPreloadBanner {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    header.backgroundColor = [UIColor clearColor];
    
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 4, self.view.bounds.size.width - 32, 36)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 10.0;
    card.layer.masksToBounds = YES;
    [header addSubview:card];
    
    _bannerSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _bannerSpinner.color = [UIColor systemBlueColor];
    _bannerSpinner.frame = CGRectMake(12, 8, 20, 20);
    [_bannerSpinner startAnimating];
    [card addSubview:_bannerSpinner];
    
    _bannerIcon = [[UIImageView alloc] initWithFrame:CGRectMake(12, 8, 20, 20)];
    _bannerIcon.contentMode = UIViewContentModeScaleAspectFit;
    _bannerIcon.hidden = YES;
    [card addSubview:_bannerIcon];
    
    _bannerLabel = [[UILabel alloc] initWithFrame:CGRectMake(40, 0, card.bounds.size.width - 48, 36)];
    _bannerLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _bannerLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    _bannerLabel.textColor = [UIColor secondaryLabelColor];
    _bannerLabel.text = [PreloadManager sharedManager].statusMessage;
    [card addSubview:_bannerLabel];
    
    self.preloadBanner = header;
    self.tableView.tableHeaderView = header;
}

- (void)updatePreloadBannerUI {
    PreloadManager *pm = [PreloadManager sharedManager];
    if (pm.isPreloading) {
        self.bannerSpinner.hidden = NO;
        [self.bannerSpinner startAnimating];
        self.bannerIcon.hidden = YES;
        self.bannerLabel.text = pm.statusMessage.length ? pm.statusMessage : LOC(@"Đang tải trước container...", @"Preloading containers...");
        self.bannerLabel.textColor = [UIColor systemBlueColor];
        self.tableView.tableHeaderView = self.preloadBanner;
    } else if (pm.isFinished) {
        [self.bannerSpinner stopAnimating];
        self.bannerSpinner.hidden = YES;
        self.bannerIcon.hidden = NO;
        self.bannerIcon.image = [UIImage systemImageNamed:@"checkmark.circle.fill"];
        self.bannerIcon.tintColor = [UIColor systemGreenColor];
        self.bannerLabel.text = pm.statusMessage;
        self.bannerLabel.textColor = [UIColor labelColor];
        
        // Ẩn dần thanh banner sau 2 giây khi đã tải xong để trả lại không gian thoáng đãng
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if ([PreloadManager sharedManager].isFinished) {
                [UIView animateWithDuration:0.3 animations:^{
                    self.preloadBanner.alpha = 0.0;
                } completion:^(BOOL finished) {
                    if ([PreloadManager sharedManager].isFinished) {
                        self.tableView.tableHeaderView = nil;
                        self.preloadBanner.alpha = 1.0;
                    }
                }];
            }
        });
    }
}

- (void)onPreloadStatusChanged {
    [self updatePreloadBannerUI];
}

- (void)onPreloadFinished {
    [self.refreshControl endRefreshing];
    [self updatePreloadBannerUI];
}

- (void)handlePullToRefresh {
    [[PreloadManager sharedManager] clearCacheForPath:nil];
    [[PreloadManager sharedManager] startPreloading];
    [self updatePreloadBannerUI];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)updateLocalizedUI {
    self.navigationItem.title = LOC(NSSENCRYPT("Scoped File"), NSSENCRYPT("Scoped File"));
    self.tabBarItem.title = LOC(@"Tệp tin", @"Files");
    self.langButton.title = [Localization languageCode];
    [self.tableView reloadData];
}

- (void)onLanguageChanged {
    [self updateLocalizedUI];
}

- (void)toggleLanguage {
    [Localization toggleLanguage];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    [self updatePreloadBannerUI];
    [self.tableView reloadData];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.navigationController.navigationBar.prefersLargeTitles = NO;
}

#pragma mark - Actions

- (void)showAddBookmarkMenu {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(NSSENCRYPT("Tùy Chọn Quản Lý"), NSSENCRYPT("Management Options"))
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(NSSENCRYPT("Nhập tệp vào Thư viện nội bộ..."), NSSENCRYPT("Import Files into App Documents..."))
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [self showDocumentPickerForInternalDocuments];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(NSSENCRYPT("Thêm Thư mục tùy chỉnh vào danh sách..."), NSSENCRYPT("Add Custom Folder Bookmark..."))
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [self promptAddCustomFolder];
    }]];
    
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(NSSENCRYPT("Hủy"), NSSENCRYPT("Cancel"))
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.barButtonItem = (self.navigationItem.rightBarButtonItems.count > 1)
            ? self.navigationItem.rightBarButtonItems[1]
            : self.navigationItem.rightBarButtonItem;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showDocumentPickerForInternalDocuments {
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
    
    NSString *destDir = [ScopeManager appDocumentsPath];
    NSMutableArray<NSString *> *errors = [NSMutableArray array];
    NSUInteger success = [ScopeManager importItemsAtURLs:urls toDirectory:destDir errors:errors];
    
    NSString *msg = nil;
    if (errors.count > 0 && success == 0) {
        msg = [NSString stringWithFormat:LOC(NSSENCRYPT("Nhập thất bại:\n%@"), NSSENCRYPT("Import failed:\n%@")), [errors componentsJoinedByString:@"\n"]];
    } else if (errors.count > 0) {
        msg = [NSString stringWithFormat:LOC(NSSENCRYPT("Đã nhập thành công %lu tệp vào Thư viện nội bộ.\nLỗi %lu tệp:\n%@"), NSSENCRYPT("Imported %lu files into App Documents.\n%lu failed:\n%@")),
               (unsigned long)success, (unsigned long)errors.count, [errors componentsJoinedByString:@"\n"]];
    } else {
        msg = [NSString stringWithFormat:LOC(NSSENCRYPT("Đã nhập thành công %lu tệp vào Thư viện nội bộ!"), NSSENCRYPT("Successfully imported %lu files into App Documents!")), (unsigned long)success];
    }
    
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(NSSENCRYPT("Kết Quả Nhập Tệp"), NSSENCRYPT("Import Result"))
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(NSSENCRYPT("Đóng"), NSSENCRYPT("Dismiss")) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    [self documentPicker:controller didPickDocumentsAtURLs:@[url]];
}

- (void)showAuthorInfo {
    AuthorInfoController *authorVC = [[AuthorInfoController alloc] init];
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    [self.navigationController pushViewController:authorVC animated:YES];
}

- (void)promptAddCustomFolder {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Thêm Thư mục", @"Add Folder")
                                                                   message:LOC(@"Nhập đường dẫn đầy đủ của thư mục bạn muốn thêm vào danh sách:",
                                                                               @"Enter the full path of the directory you want to add:")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = LOC(@"Tên hiển thị (ví dụ: Downloads)", @"Display name (e.g. Downloads)");
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"/private/var/...";
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    
    UIAlertAction *addAction = [UIAlertAction actionWithTitle:LOC(@"Thêm", @"Add") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *name = alert.textFields[0].text;
        NSString *path = alert.textFields[1].text;
        if (path.length > 0) {
            if (name.length == 0) name = [path lastPathComponent];
            [[ScopeManager sharedManager] addCustomFolder:path name:name];
            [self.tableView reloadData];
        }
    }];
    
    [alert addAction:addAction];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Hủy", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table view data source

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) {
        return LOC(@"THƯ VIỆN NỘI BỘ", @"APP DOCUMENTS");
    }
    return LOC(@"DANH MỤC PHẠM VI TRUY CẬP", @"ALLOWED DIRECTORIES & CONTAINERS");
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return LOC(NSSENCRYPT("Bộ nhớ Documents riêng của Scoped File dùng để lưu trữ và quản lý dữ liệu an toàn."),
                   NSSENCRYPT("Scoped File's dedicated internal storage for saving and managing files safely."));
    }
    return LOC(@"Chỉ các container và phân vùng trong phạm vi trên mới được cấp quyền truy cập an toàn.",
               @"Only containers within the allowed scopes above will be safely accessible.");
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return [ScopeManager sharedManager].internalDocumentsFolder ? 1 : 0;
    }
    return [ScopeManager sharedManager].allowedFolders.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *CellId = @"ScopeBookmarkCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:CellId];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }
    
    ScopedFolder *folder = (indexPath.section == 0) ? [ScopeManager sharedManager].internalDocumentsFolder
                                                    : [ScopeManager sharedManager].allowedFolders[indexPath.row];
    cell.textLabel.text = [folder displayName];
    cell.detailTextLabel.text = [folder displaySubtitle];
    
    UIImageConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightMedium];
    cell.imageView.image = [UIImage systemImageNamed:folder.iconName withConfiguration:config];
    if (indexPath.section == 0) {
        cell.imageView.tintColor = [UIColor systemIndigoColor];
    } else {
        cell.imageView.tintColor = folder.isSystemScope ? [UIColor systemBlueColor] : [UIColor systemOrangeColor];
    }
    
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    
    ScopedFolder *folder = (indexPath.section == 0) ? [ScopeManager sharedManager].internalDocumentsFolder
                                                    : [ScopeManager sharedManager].allowedFolders[indexPath.row];
    if (!folder) return;
    
    // Kiểm tra phạm vi cho phép
    if (![[ScopeManager sharedManager] isPathAllowed:folder.path]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Từ chối Truy cập", @"Access Denied")
                                                                       message:[NSString stringWithFormat:LOC(@"Đường dẫn không nằm trong ranh giới cho phép:\n%@",
                                                                                                              @"Path is outside allowed scope boundaries:\n%@"), folder.path]
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    
    // Phân luồng thư mục hoặc tệp lẻ
    struct stat st;
    memset(&st, 0, sizeof(st));
    BOOL isDir = YES;
    if (wq_stat(folder.path, &st)) {
        isDir = S_ISDIR(st.st_mode);
    }
    
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    if (isDir) {
        FileBrowserController *browser = [[FileBrowserController alloc] initWithPath:folder.path title:[folder displayName]];
        [self.navigationController pushViewController:browser animated:YES];
    } else {
        FileViewerController *viewer = [[FileViewerController alloc] initWithFilePath:folder.path];
        [self.navigationController pushViewController:viewer animated:YES];
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UIContextualAction *importAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                                   title:LOC(NSSENCRYPT("Nhập tệp"), NSSENCRYPT("Import"))
                                                                                 handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self showDocumentPickerForInternalDocuments];
            completionHandler(YES);
        }];
        importAction.backgroundColor = [UIColor systemBlueColor];
        importAction.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
        return [UISwipeActionsConfiguration configurationWithActions:@[importAction]];
    }
    
    ScopedFolder *folder = [ScopeManager sharedManager].allowedFolders[indexPath.row];
    if (!folder.isSystemScope) {
        UIContextualAction *deleteAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                                   title:LOC(@"Xóa", @"Delete")
                                                                                 handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [[ScopeManager sharedManager] removeCustomFolderAtIndex:indexPath.row];
            [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
            completionHandler(YES);
        }];
        return [UISwipeActionsConfiguration configurationWithActions:@[deleteAction]];
    }
    return nil;
}

- (void)showLogViewer {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.title = @"hotd0g / Log";
    vc.view.backgroundColor = [UIColor systemBackgroundColor];

    UITextView *tv = [[UITextView alloc] initWithFrame:vc.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    NSString *initial = wq_log_text();
    tv.text = initial.length ? initial : @"Chưa có log. Bấm 'Test' hoặc mở thử 1 thư mục.";
    [vc.view addSubview:tv];

    UIBarButtonItem *closeBtn = [[UIBarButtonItem alloc] initWithTitle:LOC(@"Đóng", @"Close")
                                                                 style:UIBarButtonItemStylePlain
                                                                target:nil
                                                                action:nil];
    __weak UIViewController *weakVC = vc;
    closeBtn.primaryAction = [UIAction actionWithHandler:^(__kindof UIAction * _Nonnull action) {
        [weakVC dismissViewControllerAnimated:YES completion:nil];
    }];

    UIBarButtonItem *copyBtn = [[UIBarButtonItem alloc] initWithTitle:@"Copy"
                                                                style:UIBarButtonItemStylePlain
                                                               target:nil
                                                               action:nil];
    copyBtn.primaryAction = [UIAction actionWithHandler:^(__kindof UIAction * _Nonnull action) {
        [UIPasteboard generalPasteboard].string = tv.text ?: @"";
    }];

    UIBarButtonItem *testBtn = [[UIBarButtonItem alloc] initWithTitle:@"Test"
                                                                style:UIBarButtonItemStyleDone
                                                               target:nil
                                                               action:nil];
    testBtn.primaryAction = [UIAction actionWithHandler:^(__kindof UIAction * _Nonnull action) {
        tv.text = @"Đang kiểm tra hotd0g...";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            hd_set_logger(^(NSString *line) { wq_log(@"[hotd0g] %@", line); });
            NSDictionary *idInfo = hd_identity();
            wq_log(@"=== TEST START === os=%@ build=%@ uid=%@ bundle=%@",
                   idInfo[@"os"], idInfo[@"build"], idInfo[@"uid"], idInfo[@"bundleID"]);
            NSDictionary *conn = hd_connect();
            wq_log(@"TEST connect: %@", conn);
            for (NSString *p in @[
                @"/private/var/mobile/Containers/Data/Application",
                @"/private/var/mobile/Containers",
                @"/private/var/mobile/Media",
                @"/private/var/mobile/Library"
            ]) {
                BOOL ok = wq_grant(p);
                NSString *errText = nil;
                NSArray *items = wq_list(p, &errText);
                wq_log(@"TEST %@ -> grant=%d list=%lu err=%@",
                       p, ok, (unsigned long)items.count, errText ?: @"none");
            }
            wq_log(@"=== TEST END ===");
            dispatch_async(dispatch_get_main_queue(), ^{
                tv.text = wq_log_text();
                if (tv.text.length > 0) {
                    [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)];
                }
            });
        });
    }];

    vc.navigationItem.leftBarButtonItem = closeBtn;
    vc.navigationItem.rightBarButtonItems = @[testBtn, copyBtn];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == 1) {
        [[ScopeManager sharedManager] removeCustomFolderAtIndex:indexPath.row];
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
    }
}

@end
