import Foundation
import DuoUpdaterCore

// Answer the registered endpoints locally. An incomplete Squirrel query
// receives the older release seen on the public endpoint.
private final class RecipeResponse: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let body: String
        switch url.absoluteString {
        case "https://www.codebuddy.cn/v2/update?platform=ide-darwin-arm64":
            body = #"{"version":"5.1.0.46905490","url":"https://download.codebuddy.cn/aiide/darwin-arm64/WorkBuddyCode-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip","productVersion":"5.1.0.46905490","sha256hash":""}"#
        case "https://fixtures.invalid/legacy":
            body = #"{"url":"https://download.codebuddy.cn/aiide/darwin-arm64/CodeBuddy-darwin-arm64-5.0.0.45707234-80058dbc-cn.zip","productVersion":"5.0.0.45707234","sha256hash":"05a08e830c0422df530114a4c1cb6c3a4e5b3961230d80b55dd38070136f926c"}"#
        case "https://fixtures.invalid/sibling":
            body = #"{"url":"https://download.codebuddy.cn/aiide/darwin-arm64/WorkBuddy-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip","productVersion":"5.1.0.46905490"}"#
        case "https://fixtures.invalid/intel":
            body = #"{"url":"https://download.codebuddy.cn/aiide/darwin-x64/WorkBuddyCode-darwin-x64-5.1.0.46905490-03118aa3-cn.zip","productVersion":"5.1.0.46905490"}"#
        case "https://release.gitkraken.com/darwin-arm64/RELEASES?v=0.0.0&darwin=24.0.0":
            body = #"{"name":"12.8.0","url":"https://api.gitkraken.dev/releases/production/darwin/arm64/12.8.0/GitKraken-v12.8.0.zip"}"#
        case "https://fixtures.invalid/beta":
            body = #"{"name":"12.9.0-beta.1"}"#
        default:
            body = #"{"name":"12.7.0"}"#
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

public enum RecipeProbe {
    private enum Failure: Error { case mismatch(String) }
    private static func check(_ ok: Bool, _ name: String) throws {
        guard ok else { throw Failure.mismatch(name) }
    }

    public static func run() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RecipeResponse.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let source = VendorProbeSource(session: session)
        guard let cn = VendorProbeRegistry.recipes.first(where: { $0.bundleID == "com.tencent.codebuddycn" && $0.channel == .stable }),
              let git = VendorProbeRegistry.recipes.first(where: { $0.bundleID == "com.axosoft.gitkraken" && $0.channel == .stable })
        else { throw Failure.mismatch("stable probes") }
        let renamed = await source.probeDiagnostic(cn)
        try check(renamed.remote?.version == "5.1.0.46905490" &&
                  renamed.remote?.shortVersion == "5.1.0" &&
                  renamed.remote?.downloadURL?.lastPathComponent == "WorkBuddyCode-darwin-arm64-5.1.0.46905490-03118aa3-cn.zip" &&
                  renamed.remote?.vendorInstallerKind == .zip && renamed.remote?.expectedSHA256 == nil &&
                  renamed.warnings.contains(.checksumPatternNoMatch), "renamed ZIP")
        print("CASE codebuddy-renamed-zip")
        let legacy = await source.probeDiagnostic(cn.with(url: URL(string: "https://fixtures.invalid/legacy")!))
        try check(legacy.remote?.downloadURL?.lastPathComponent == "CodeBuddy-darwin-arm64-5.0.0.45707234-80058dbc-cn.zip" &&
                  legacy.remote?.expectedSHA256 == "05a08e830c0422df530114a4c1cb6c3a4e5b3961230d80b55dd38070136f926c", "legacy ZIP")
        for name in ["sibling", "intel"] {
            let result = await source.probeDiagnostic(cn.with(url: URL(string: "https://fixtures.invalid/\(name)")!))
            try check(result.remote?.shortVersion == "5.1.0" && result.remote?.vendorInstallerKind == nil, name)
        }
        print("CASE codebuddy-legacy-and-decoys")
        let release = await source.probeDiagnostic(git)
        try check(release.remote?.shortVersion == "12.8.0" &&
                  release.remote?.downloadURL?.absoluteString == "https://api.gitkraken.dev/releases/production/darwin/arm64/12.8.0/GitKraken-v12.8.0.zip", "Squirrel release")
        let beta = await source.probeDiagnostic(git.with(url: URL(string: "https://fixtures.invalid/beta")!))
        try check(beta.remote == nil && beta.failure != nil, "prerelease")
        print("CASE gitkraken-stable-query")

        for (id, heading, older, detected) in [
            ("notion.id", "7.46.0", "7.45.0", "7.48.0"),
            ("com.mongodb.compass", "1.53.4", "1.53.3", "1.54.1")
        ] {
            guard let recipe = ChangelogRecipeRegistry.recipe(forBundleID: id) else { throw Failure.mismatch(id) }
            for version in [heading, older] {
                let entry = try CompositorCoreProbe.decodedHeading(recipe, version: version)
                let warning = Verify.changelogLagWarning(recipe, entry: entry, detected: detected)
                try check(entry == version && (warning == nil) == (version == heading), id)
            }
        }
        print("CASE exact-changelog-lag")

        for (id, domain, key) in [
            ("com.itsytv.app", "itsytv.app", "PyW56wd83Q4gEUVYTq1FHfclHB5ecekBPUeoos0TQdc="),
            ("com.nickustinov.itsypad", "itsypad.app", "V6gzc4O3+xXui/9vWzPjQDevwkeuaRgiog28aCB9EHc=")
        ] {
            let entries = AuditedUpdateFeeds.entries.filter { $0.bundleID == id }
            guard entries.count == 1, let entry = entries.first else { throw Failure.mismatch(id) }
            try check(entry.recipeID == "sparkle:\(id):stable" && entry.app.releaseChannel == .stable &&
                      entry.app.sparkleFeedURL?.absoluteString == "https://\(domain)/appcast.xml" &&
                      entry.app.sparkleEdPublicKey == key, id)
        }
        print("CASE itsy-sparkle-stable")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = try decoder.decode(InstallIdentities.self, from: Data(recipeIdentityJSON.utf8))
        for (id, first, team, key) in [
            ("github:qiudaomao/Retty:stable", "0.1.9", "SGZE33W2XX", nil as String?),
            ("github:nickustinov/itsytv-macos:stable", "1.6.2", "R892A93W42", "PyW56wd83Q4gEUVYTq1FHfclHB5ecekBPUeoos0TQdc="),
            ("github:nickustinov/itsypad-macos:stable", "1.18.0", "R892A93W42", "V6gzc4O3+xXui/9vWzPjQDevwkeuaRgiog28aCB9EHc=")
        ] {
            guard let record = records.entries[id] else { throw Failure.mismatch(id) }
            try check(record.firstSeenVersion == first && record.teamIdentifier == team &&
                      record.sparklePublicKey == key, id)
            var drift = record
            drift.teamIdentifier = nil
            try check(!InstallIdentities.changes(from: record, to: drift).isEmpty, "Team drift")
            if let key, let bundle = record.bundleIdentifier {
                guard let monitor = records.entries["sparkle:\(bundle):stable"] else { throw Failure.mismatch(id) }
                try check(monitor.sparklePublicKey == key &&
                          InstallIdentities.changes(from: record, to: monitor).isEmpty, id)
                drift = record
                drift.sparklePublicKey = nil
                try check(!InstallIdentities.changes(from: record, to: drift).isEmpty, "key drift")
            }
        }
        print("CASE installer-identity-continuity")
    }
}
