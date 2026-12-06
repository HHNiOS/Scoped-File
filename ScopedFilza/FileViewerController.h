//
//  FileViewerController.h
//  ScopedFilza
//
//  Created for ScopedFilza project.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface FileViewerController : UIViewController

@property (nonatomic, copy, readonly) NSString *filePath;

- (instancetype)initWithFilePath:(NSString *)filePath;

@end

NS_ASSUME_NONNULL_END
