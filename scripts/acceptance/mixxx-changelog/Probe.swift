import DuoUpdaterCore
import Foundation

enum Failure: Error {
    case targetManual, previousManual, snapshot
}

let bundleID = "org.mixxx.mixxx"
let page = #"""
    <h2><a href="/next">2.6.2</a> (unreleased)<a class="headerlink" href="#next"></a></h2>
    <ul><li><p>Not released.</p></li></ul>
    <h2><a class="reference external" href="https://github.com/mixxxdj/mixxx/milestone/52">2.6.1</a> (2026-12-22)<a class="headerlink" href="#v2-6-1" title="Permalink to this heading"></a></h2>
    <ul class="simple">
    <li><p>Effects: Fix Tremolo crash when the beat length is zero <a class="reference external" href="https://github.com/mixxxdj/mixxx/pull/17759">#17759</a></p></li>
    </ul>
    """#
guard let stable = ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable, version: "2.6.1"),
      stable.pageURL(forVersion: "2.6.1", feedPage: nil)?.absoluteString ==
        "https://manual.mixxx.org/2.6/en/chapters/appendix/changelog",
      let log = ChangelogExtractor.extract(from: page, using: stable, version: "2.6.1"),
      log.entries.map(\.version) == ["2.6.1"],
      log.entries.first?.items == ["Effects: Fix Tremolo crash when the beat length is zero #17759"] else {
    throw Failure.targetManual
}
print("CASE mixxx-target-manual")

guard let previous = ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: .stable, version: "2.5.7"),
      previous.pageURL(forVersion: "2.5.7", feedPage: nil)?.absoluteString ==
        "https://manual.mixxx.org/2.5/en/chapters/appendix/changelog",
      previous.pageURL(forVersion: nil, feedPage: nil)?.absoluteString ==
        "https://manual.mixxx.org/latest/en/chapters/appendix/changelog" else {
    throw Failure.previousManual
}
print("CASE mixxx-previous-manual")

for channel in [ReleaseChannel.beta, .alpha, .nightly] {
    guard ChangelogRecipeRegistry.recipe(forBundleID: bundleID, channel: channel, version: "2.6.1") == nil else {
        throw Failure.snapshot
    }
}
print("CASE mixxx-snapshot-refusal")
