import Foundation
import Testing
@testable import DuoUpdaterCore

struct ICollectionsChangelogTests {
    @Test func vendorRTFBulletsAndFormatting() throws {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.naarak.Collections"))
        let body = #"""
        {\rtf1\ansi\ansicpg1252
        iCollections 9.8.6\
        What\'92s new in v.9.8.6\
            \'95  Compatibility with the latest macOS release\
            \'95  Bug fix\
        What\'92s new in v.9.8.5\
            \'95  Improved color rendering and darkening\
            \'95  File tags are now displayed in the Folder > Contents menu\
        }
        """#
        let log = try #require(ChangelogService.parse(recipe, body: body))
        #expect(log.entries.map(\.version) == ["9.8.6", "9.8.5"])
        #expect(log.entries[0].items == ["Compatibility with the latest macOS release", "Bug fix"])
        #expect(log.entries[1].items.last == "File tags are now displayed in the Folder > Contents menu")
        #expect(ChangelogService.parse(recipe, body: "<html>What’s new in v.9.8.6</html>") == nil)
        #expect(ChangelogRecipeRegistry.recipe(forBundleID: "com.naarak.CollectionsPro") == nil)
    }
}
