import Foundation
import Testing
@testable import DuoUpdaterCore

struct RexChannelTests {
    @Test func explicitPreferenceOverridesPublicShippedFeed() {
        for feed in [RexChannel.stableFeed, RexChannel.previewFeed, RexChannel.snapshotFeed] {
            #expect(RexChannel.resolve(preference: "stable", declaredFeed: feed)
                == ResolvedChannel(channel: .stable, feedOverride: RexChannel.stableFeed))
            #expect(RexChannel.resolve(preference: "preview", declaredFeed: feed)
                == ResolvedChannel(channel: .preview, feedOverride: RexChannel.previewFeed))
            #expect(RexChannel.resolve(preference: "snapshot", declaredFeed: feed)
                == ResolvedChannel(channel: .nightly, feedOverride: RexChannel.snapshotFeed))
        }
    }

    @Test func missingOrUnknownPreferenceKeepsTheShippedFeed() {
        for preference in [nil, "unknown"] as [String?] {
            #expect(RexChannel.resolve(preference: preference, declaredFeed: RexChannel.previewFeed)?.channel == .preview)
            #expect(RexChannel.resolve(preference: preference, declaredFeed: RexChannel.snapshotFeed)?.channel == .nightly)
        }
    }

    @Test func armOnlyBundlesStayOnTheirOwnFeeds() {
        for feed in [RexChannel.armStableFeed, RexChannel.armPreviewFeed, RexChannel.armSnapshotFeed] {
            #expect(RexChannel.resolve(preference: "stable", declaredFeed: feed)?.feedOverride == RexChannel.armStableFeed)
            #expect(RexChannel.resolve(preference: "preview", declaredFeed: feed)?.feedOverride == RexChannel.armPreviewFeed)
            #expect(RexChannel.resolve(preference: "snapshot", declaredFeed: feed)?.feedOverride == RexChannel.armSnapshotFeed)
            #expect(RexChannel.resolve(preference: nil, declaredFeed: feed)?.feedOverride == feed)
        }
        #expect(RexChannel.resolve(preference: nil, declaredFeed: RexChannel.stableFeed)?.channel == .stable)
    }

    @Test func unrecognizedFeedIsNotOverridden() {
        let otherFeed = URL(string: "https://blob.superlogical.com/public/rex-app/custom/appcast.xml")!
        #expect(RexChannel.resolve(preference: "snapshot", declaredFeed: otherFeed) == nil)
    }

    @Test func toggleChangesFingerprintWithoutBundleMetadata() {
        #expect(RexChannel.resolve(preference: nil) == nil)
        #expect(RexChannel.resolve(preference: "preview") != RexChannel.resolve(preference: "snapshot"))
    }
}
