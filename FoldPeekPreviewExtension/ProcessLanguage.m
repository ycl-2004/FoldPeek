#import <Foundation/Foundation.h>

/// Has this process take Simplified Chinese, the interface's only language, for
/// the reader's, as if launched with `-AppleLanguages`.
///
/// The project declares the language, and the names of file types and dates
/// follow that. In an extension everything else follows the reader's list: the
/// words of errors, sizes, menus, and the player, and where a comma stands in
/// Han text. The system launches the extension with that list, and the runtime
/// reads it before any code of ours, so this runs as the binary is loaded. Swift
/// has no such hook, hence the one file in Objective-C.
///
/// Launch arguments last as long as the process. Nothing is written to disk.
__attribute__((constructor)) static void ReadAsSimplifiedChinese(void) {
    // File names keep the order Finder shows them in, which goes by the reader's
    // own list. Foundation reads that with the first comparison and keeps it.
    [@"a" localizedStandardCompare:@"b"];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *launchArguments = [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy];
    launchArguments[@"AppleLanguages"] = @[@"zh-Hans"];
    // Setting a volatile domain that exists is documented to raise.
    [defaults removeVolatileDomainForName:NSArgumentDomain];
    [defaults setVolatileDomain:launchArguments forName:NSArgumentDomain];
}
