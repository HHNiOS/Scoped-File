//
//  main.m
//  ScopedFilza
//

#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import "WQAccess.h"
#import "WQLaunchServices.h"

static BOOL sf_confirm_full_scan(NSString *what, int64_t ids, double seconds) {
    return YES;
}

static void sf_full_scan_progress(int64_t done, int64_t total, BOOL finished) {
}

int main(int argc, char * argv[]) {
    @autoreleasepool {
        // Đăng ký bộ phân giải nhãn container và nhà cung cấp danh sách LaunchServices
        wq_set_container_label_resolver(wq_bundle_id_for_container);
        wq_set_container_list_provider(wq_ls_container_paths);
        wq_set_full_scan_ui(sf_confirm_full_scan, sf_full_scan_progress);
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
