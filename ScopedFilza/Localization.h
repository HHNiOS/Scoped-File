//
//  Localization.h
//  ScopedFilza
//
//  Quản lý ngôn ngữ song ngữ Tiếng Việt & English
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AppLanguage) {
    AppLanguageVI = 0, // Tiếng Việt (Mặc định)
    AppLanguageEN = 1  // English
};

#ifdef __cplusplus
extern "C" {
#endif
extern NSString * const kAppLanguageDidChangeNotification;
#ifdef __cplusplus
}
#endif

@interface Localization : NSObject

+ (AppLanguage)currentLanguage;
+ (void)setLanguage:(AppLanguage)language;
+ (void)toggleLanguage;
+ (NSString *)languageCode;
+ (NSString *)languageTitle;

+ (NSString *)textVI:(NSString *)vi EN:(NSString *)en;

@end

#define LOC(vi, en) [Localization textVI:(vi) EN:(en)]

NS_ASSUME_NONNULL_END
