//
//  FileBrowserController.h
//  ScopedFilza
//
//  Created for ScopedFilza project.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FileBrowserController : UITableViewController

@property (nonatomic, copy) NSString *currentPath;

- (instancetype)initWithPath:(NSString *)path title:(nullable NSString *)title;

@end

NS_ASSUME_NONNULL_END
