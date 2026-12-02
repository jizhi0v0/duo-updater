import Foundation

enum com_apple_IconComposer {
    static let set = AppRecipeSet(
        family: "com-apple-IconComposer",
        changelogPages: [
            // History: docs/app-audits/com-apple-IconComposer.md#历史与实测
            // Apple's section retains its own product and release labels. Standalone
            // and Xcode-bundled copies use different version numbers under this ID.
            "com.apple.iconcomposer": URL(string: "https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes#Icon-Composer")!,
        ])
}
