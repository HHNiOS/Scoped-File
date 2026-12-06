//
//  Localization.m
//  ScopedFilza
//

#import "Localization.h"

NSString * const kAppLanguageDidChangeNotification = @"kAppLanguageDidChangeNotification";
static NSString * const kPrefKeyLanguage = @"kScopedFilzaAppLanguage";

@implementation Localization

+ (AppLanguage)currentLanguage {
    NSNumber *val = [[NSUserDefaults standardUserDefaults] objectForKey:kPrefKeyLanguage];
    if (!val) {
        return AppLanguageVI; // Mặc định là Tiếng Việt
    }
    return (AppLanguage)[val integerValue];
}

+ (void)setLanguage:(AppLanguage)language {
    [[NSUserDefaults standardUserDefaults] setInteger:language forKey:kPrefKeyLanguage];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:kAppLanguageDidChangeNotification object:nil];
}

+ (void)toggleLanguage {
    AppLanguage cur = [self currentLanguage];
    [self setLanguage:(cur == AppLanguageVI ? AppLanguageEN : AppLanguageVI)];
}

+ (NSString *)languageCode {
    return [self currentLanguage] == AppLanguageVI ? @"VI" : @"EN";
}

+ (NSString *)languageTitle {
    return [self currentLanguage] == AppLanguageVI ? @"Tiếng Việt" : @"English";
}

+ (NSString *)textVI:(NSString *)vi EN:(NSString *)en {
    return [self currentLanguage] == AppLanguageVI ? vi : en;
}

@end
