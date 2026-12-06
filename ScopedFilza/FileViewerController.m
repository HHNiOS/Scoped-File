//
//  FileViewerController.m
//  ScopedFilza
//

#import "FileViewerController.h"
#import "ScopeManager.h"
#import "Localization.h"
#import "WQAccess.h"
#import <fcntl.h>
#import <unistd.h>
#import <sys/stat.h>

@interface FileViewerController () <UITextViewDelegate>
@property (nonatomic, copy, readwrite) NSString *filePath;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIBarButtonItem *saveBtn;
@property (nonatomic, assign) BOOL isBinaryPlist;
@property (nonatomic, assign) BOOL isImage;
@property (nonatomic, strong) NSData *originalData;
@end

@implementation FileViewerController

- (instancetype)initWithFilePath:(NSString *)filePath {
    self = [super init];
    if (self) {
        _filePath = [filePath copy];
        self.title = @"";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    
    // Tắt hoàn toàn tiêu đề lớn (Large Title) cho màn hình xem tệp
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.edgesForExtendedLayout = UIRectEdgeNone;
    self.extendedLayoutIncludesOpaqueBars = NO;
    
    // Tiêu đề nhỏ gọn ở thanh điều hướng chuẩn, không dùng titleView tránh lỗi Large Title đè chữ
    self.title = @"";
    self.navigationItem.title = [self.filePath lastPathComponent];
    self.navigationItem.titleView = nil;
    self.navigationItem.backButtonTitle = @"";
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    if (@available(iOS 14.0, *)) {
        self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    }
    
    // Kiểm tra phạm vi
    if (![[ScopeManager sharedManager] isPathAllowed:self.filePath]) {
        [self showScopeErrorAndExit];
        return;
    }
    
    // Nút Lưu và Chia sẻ
    UIBarButtonItem *shareBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"]
                                                                 style:UIBarButtonItemStylePlain
                                                                target:self
                                                                action:@selector(shareFile)];
    self.saveBtn = [[UIBarButtonItem alloc] initWithTitle:LOC(@"Lưu", @"Save")
                                                    style:UIBarButtonItemStyleDone
                                                   target:self
                                                   action:@selector(saveFile)];
    self.navigationItem.rightBarButtonItems = @[self.saveBtn, shareBtn];
    
    // Spinner
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    
    // Image View (Auto Layout căn chỉnh an toàn trong safeAreaLayoutGuide)
    self.imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.imageView.translatesAutoresizingMaskIntoConstraints = NO;
    self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    self.imageView.hidden = YES;
    [self.view addSubview:self.imageView];
    
    // Text View (Auto Layout ghim chặt safeAreaLayoutGuide, không bao giờ bị thanh điều hướng đè lên)
    self.textView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.textView.translatesAutoresizingMaskIntoConstraints = NO;
    self.textView.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    self.textView.backgroundColor = [UIColor systemBackgroundColor];
    self.textView.textColor = [UIColor labelColor];
    self.textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.textView.autocorrectionType = UITextAutocorrectionTypeNo;
    self.textView.delegate = self;
    [self.view addSubview:self.textView];
    
    [NSLayoutConstraint activateConstraints:@[
        [self.imageView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.imageView.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [self.imageView.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [self.imageView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        
        [self.textView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.textView.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [self.textView.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [self.textView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor]
    ]];
    
    // Keyboard notifications
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onLanguageChanged)
                                                 name:kAppLanguageDidChangeNotification
                                               object:nil];
    
    [self loadContent];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.title = @"";
    self.navigationItem.title = [self.filePath lastPathComponent];
    self.navigationItem.titleView = nil;
    
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *navBarAppearance = [[UINavigationBarAppearance alloc] init];
        [navBarAppearance configureWithOpaqueBackground];
        navBarAppearance.backgroundColor = [UIColor systemBackgroundColor];
        self.navigationController.navigationBar.standardAppearance = navBarAppearance;
        self.navigationController.navigationBar.scrollEdgeAppearance = navBarAppearance;
        self.navigationController.navigationBar.compactAppearance = navBarAppearance;
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *defaultAppearance = [[UINavigationBarAppearance alloc] init];
        [defaultAppearance configureWithDefaultBackground];
        self.navigationController.navigationBar.standardAppearance = defaultAppearance;
        self.navigationController.navigationBar.scrollEdgeAppearance = defaultAppearance;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)onLanguageChanged {
    self.saveBtn.title = LOC(@"Lưu", @"Save");
}

#pragma mark - Scope Enforcement

- (void)showScopeErrorAndExit {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Vi phạm Ranh giới (Scope)", @"Scope Boundary Violation")
                                                                   message:[NSString stringWithFormat:LOC(@"Tệp tin nằm ngoài phạm vi an toàn:\n%@",
                                                                                                          @"File is outside allowed scope boundaries:\n%@"), self.filePath]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Quay lại", @"Go Back") style:UIAlertActionStyleCancel handler:^(UIAlertAction * _Nonnull action) {
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Content Loading

- (void)loadContent {
    [self.spinner startAnimating];
    
    NSString *path = self.filePath;
    NSString *ext = path.pathExtension.lowercaseString;
    
    if ([@[@"png", @"jpg", @"jpeg", @"gif", @"heic", @"bmp", @"tiff"] containsObject:ext]) {
        self.isImage = YES;
    }
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        wq_grant(path);
        
        NSString *err = nil;
        NSData *data = wq_read(path, 20 * 1024 * 1024, &err);
        self.originalData = data;
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.spinner stopAnimating];
            self.navigationItem.titleView = nil;
            self.navigationItem.title = [self.filePath lastPathComponent];
            
            if (!data) {
                self.textView.text = [NSString stringWithFormat:@"%@:\n%@", LOC(@"Không thể đọc tệp tin", @"Cannot read file"), err ?: LOC(@"Tệp rỗng hoặc không có quyền", @"File empty or permission denied")];
                self.textView.editable = NO;
                return;
            }
            
            if (self.isImage) {
                UIImage *img = [UIImage imageWithData:data];
                if (img) {
                    self.textView.hidden = YES;
                    self.imageView.hidden = NO;
                    self.imageView.image = img;
                    return;
                }
            }
            
            // Xử lý Plist (Binary hoặc XML)
            NSPropertyListFormat format;
            NSError *plistErr = nil;
            id plistObj = [NSPropertyListSerialization propertyListWithData:data
                                                                    options:0
                                                                     format:&format
                                                                      error:&plistErr];
            if (plistObj && !plistErr) {
                self.isBinaryPlist = (format == NSPropertyListBinaryFormat_v1_0);
                
                NSData *xmlData = [NSPropertyListSerialization dataWithPropertyList:plistObj
                                                                             format:NSPropertyListXMLFormat_v1_0
                                                                            options:0
                                                                              error:nil];
                if (xmlData) {
                    NSString *xmlStr = [[NSString alloc] initWithData:xmlData encoding:NSUTF8StringEncoding];
                    self.textView.text = xmlStr;
                    return;
                }
            }
            
            // Thử giải mã text UTF-8 / ASCII / ISO-8859-1
            NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (!str) {
                str = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
            }
            
            if (str) {
                self.textView.text = str;
            } else {
                self.textView.text = [self hexDumpForData:data];
                self.textView.editable = NO;
            }
        });
    });
}

- (NSString *)hexDumpForData:(NSData *)data {
    NSUInteger len = MIN(data.length, (NSUInteger)4096);
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    NSMutableString *hexStr = [NSMutableString stringWithFormat:LOC(@"[Dữ liệu Nhị phân: %lu bytes - Xem trước %lu bytes]\n\n",
                                                                    @"[Binary Data: %lu bytes - Preview %lu bytes]\n\n"), (unsigned long)data.length, (unsigned long)len];
    
    for (NSUInteger i = 0; i < len; i += 16) {
        [hexStr appendFormat:@"%08lx: ", (unsigned long)i];
        for (NSUInteger j = 0; j < 16; j++) {
            if (i + j < len) {
                [hexStr appendFormat:@"%02x ", bytes[i + j]];
            } else {
                [hexStr appendString:@"   "];
            }
        }
        [hexStr appendString:@" "];
        for (NSUInteger j = 0; j < 16 && (i + j) < len; j++) {
            unsigned char c = bytes[i + j];
            [hexStr appendFormat:@"%c", (c >= 32 && c <= 126) ? c : '.'];
        }
        [hexStr appendString:@"\n"];
    }
    return hexStr;
}

#pragma mark - Actions

- (void)saveFile {
    if (!self.textView.isEditable) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Chỉ đọc", @"Read Only")
                                                                       message:LOC(@"Tệp tin này hiện ở chế độ chỉ đọc.", @"This file is currently in read-only mode.")
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    
    if (![[ScopeManager sharedManager] isPathAllowed:self.filePath]) {
        [self showScopeErrorAndExit];
        return;
    }
    
    NSString *text = self.textView.text;
    NSData *dataToWrite = nil;
    
    if (self.isBinaryPlist || [self.filePath.pathExtension.lowercaseString isEqualToString:@"plist"]) {
        NSData *xmlData = [text dataUsingEncoding:NSUTF8StringEncoding];
        NSError *parseErr = nil;
        id plistObj = [NSPropertyListSerialization propertyListWithData:xmlData
                                                                options:0
                                                                 format:NULL
                                                                  error:&parseErr];
        if (parseErr || !plistObj) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Lỗi Cú pháp Plist", @"Plist Syntax Error")
                                                                           message:[NSString stringWithFormat:LOC(@"Không thể phân tích cú pháp Plist:\n%@\n\nBạn có muốn lưu nội dung thô (text) không?",
                                                                                                                  @"Failed to parse Plist syntax:\n%@\n\nDo you want to save as raw text instead?"), parseErr.localizedDescription]
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Lưu thô", @"Save Raw") style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
                [self executeSaveWithData:[text dataUsingEncoding:NSUTF8StringEncoding]];
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Tiếp tục sửa", @"Keep Editing") style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
        
        if (self.isBinaryPlist) {
            dataToWrite = [NSPropertyListSerialization dataWithPropertyList:plistObj
                                                                     format:NSPropertyListBinaryFormat_v1_0
                                                                    options:0
                                                                      error:nil];
        } else {
            dataToWrite = xmlData;
        }
    } else {
        dataToWrite = [text dataUsingEncoding:NSUTF8StringEncoding];
    }
    
    if (!dataToWrite) {
        dataToWrite = [NSData data];
    }
    
    [self executeSaveWithData:dataToWrite];
}

- (void)executeSaveWithData:(NSData *)data {
    [self.spinner startAnimating];
    self.navigationItem.titleView = self.spinner;
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        BOOL ok = wq_write(self.filePath, data, &err);
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.spinner stopAnimating];
            self.navigationItem.titleView = nil;
            self.navigationItem.title = [self.filePath lastPathComponent];
            
            if (ok) {
                self.originalData = data;
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Thành công", @"Success")
                                                                               message:LOC(@"Đã lưu thay đổi vào tệp tin.", @"Changes saved successfully to file.")
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            } else {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"Lỗi Lưu Tệp", @"Save Failed")
                                                                               message:err ?: LOC(@"Không rõ nguyên nhân", @"Unknown error")
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:LOC(@"Đóng", @"Dismiss") style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }
        });
    });
}

- (void)shareFile {
    if (!self.filePath.length) return;
    
    // Khóa thanh điều hướng và hiển thị spinner đang chuẩn bị tệp
    for (UIBarButtonItem *btn in self.navigationItem.rightBarButtonItems) {
        btn.enabled = NO;
    }
    [self.spinner startAnimating];
    self.navigationItem.titleView = self.spinner;
    
    NSString *sourcePath = [self.filePath copy];
    NSString *fileName = [sourcePath lastPathComponent];
    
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
                const size_t chunkSize = 1024 * 1024; // 1 MB streaming buffer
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
                        if (n == 0) break; // Đã truyền toàn bộ dữ liệu tệp
                        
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
            // Trường hợp dự phòng nếu không mở được descriptor nhưng có buffer sẵn
            if (self.originalData.length > 0) {
                success = [self.originalData writeToFile:tmpFile atomically:YES];
                if (!success) errorMessage = @"Cannot write memory buffer to file";
            } else {
                errorMessage = [NSString stringWithUTF8String:strerror(errno)];
            }
        }
        
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.spinner stopAnimating];
            self.navigationItem.titleView = nil;
            self.navigationItem.title = [self.filePath lastPathComponent];
            for (UIBarButtonItem *btn in self.navigationItem.rightBarButtonItems) {
                btn.enabled = YES;
            }
            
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
                activity.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.lastObject;
            }
            
            [self presentViewController:activity animated:YES completion:nil];
        });
    });
}

#pragma mark - Keyboard Management

- (void)keyboardWillShow:(NSNotification *)note {
    NSDictionary *userInfo = note.userInfo;
    CGRect kbFrame = [userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    UIEdgeInsets insets = UIEdgeInsetsMake(self.textView.contentInset.top, 0, kbFrame.size.height, 0);
    self.textView.contentInset = insets;
    self.textView.scrollIndicatorInsets = insets;
}

- (void)keyboardWillHide:(NSNotification *)note {
    UIEdgeInsets insets = UIEdgeInsetsMake(self.textView.contentInset.top, 0, 0, 0);
    self.textView.contentInset = insets;
    self.textView.scrollIndicatorInsets = insets;
}

@end
