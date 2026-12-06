//
//  AppDelegate.m
//  ScopedFilza
//

#import "AppDelegate.h"
#import "BookmarkListController.h"
#import "PatchManagerController.h"
#import "Localization.h"
#import "PreloadManager.h"
#import "WQLaunchServices.h"
#import "WQAccess.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    // Tải trước và nạp sẵn toàn bộ danh sách container vào bộ nhớ đệm ngay khi mở ứng dụng
    [[PreloadManager sharedManager] startPreloading];
    
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    
    // Tab 1: Duyệt tệp & Danh mục phân quyền (File Browser)
    BookmarkListController *browseVC = [[BookmarkListController alloc] init];
    UINavigationController *browseNav = [[UINavigationController alloc] initWithRootViewController:browseVC];
    browseNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:LOC(@"Tệp tin", @"Files")
                                                         image:[UIImage systemImageNamed:@"folder"]
                                                 selectedImage:[UIImage systemImageNamed:@"folder.fill"]];
    browseNav.navigationBar.tintColor = [UIColor systemBlueColor];
    browseNav.navigationBar.prefersLargeTitles = NO;
    
    // Tab 2: Quản lý Patch (Patch Manager)
    PatchManagerController *patchVC = [[PatchManagerController alloc] init];
    UINavigationController *patchNav = [[UINavigationController alloc] initWithRootViewController:patchVC];
    patchNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:LOC(@"Patch", @"Patch")
                                                        image:[UIImage systemImageNamed:@"bandage"]
                                                selectedImage:[UIImage systemImageNamed:@"bandage.fill"]];
    patchNav.navigationBar.tintColor = [UIColor systemBlueColor];
    patchNav.navigationBar.prefersLargeTitles = NO;
    
    // Tab 3: Thông tin Tác giả & Liên hệ (Author & Contact)
    AuthorInfoController *authorVC = [[AuthorInfoController alloc] init];
    UINavigationController *authorNav = [[UINavigationController alloc] initWithRootViewController:authorVC];
    authorNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:LOC(@"Tác giả", @"Author")
                                                         image:[UIImage systemImageNamed:@"person.crop.circle"]
                                                 selectedImage:[UIImage systemImageNamed:@"person.crop.circle.fill"]];
    authorNav.navigationBar.tintColor = [UIColor systemBlueColor];
    authorNav.navigationBar.prefersLargeTitles = NO;
    
    UITabBarController *tabBar = [[UITabBarController alloc] init];
    tabBar.viewControllers = @[browseNav, patchNav, authorNav];
    tabBar.tabBar.tintColor = [UIColor systemBlueColor];
    
    self.window.rootViewController = tabBar;
    [self.window makeKeyAndVisible];
    
    return YES;
}

@end
