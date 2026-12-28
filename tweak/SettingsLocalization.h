#pragma once

#import <Foundation/Foundation.h>

// The embedded panel supplies its own bytes. PreferenceLoader reads its bundle.
static NSData *AGChineseStringsData(void);

static NSDictionary<NSString *, NSString *> *AGSettingsTableForLanguage(NSString *language) {
    NSString *tag = language.lowercaseString;
    if (![tag isEqualToString:@"zh"] && ![tag hasPrefix:@"zh-"] && ![tag hasPrefix:@"zh_"]) return nil;

    NSData *data = AGChineseStringsData();
    if (!data.length) return nil;
    id table = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                         format:NULL error:NULL];
    return [table isKindOfClass:NSDictionary.class] ? table : nil;
}

static NSDictionary<NSString *, NSString *> *AGSettingsTable(void) {
    static NSDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = AGSettingsTableForLanguage(NSLocale.preferredLanguages.firstObject);
    });
    return table;
}

// The English source text is also the fallback for missing or invalid entries.
static NSString *AGText(NSString *english) {
    if (!english.length) return english;
    NSString *translation = AGSettingsTable()[english];
    return [translation isKindOfClass:NSString.class] && translation.length ? translation : english;
}
