import Darwin
import Foundation

enum so_cape_app {
    static let bundleID = "so.cape.app"
    private static let notes = URL(string: "https://cape.so/changelog")!

    // History: docs/app-audits/so-cape-app.md#历史与实测
    // Cape keeps the installed build across updates. The universal ZIP is
    // the root of the manifest, and each thin build has its own URL and hash.
    enum Variant: String, CaseIterable, Sendable {
        case universal, arm64, x86_64

        func archive(_ version: String) -> String {
            let suffix = self == .universal ? "" : "-" + rawValue
            return "https://cdn.cape.so/mac/Cape-\(version)\(suffix).zip"
        }

        static func installed(at bundle: URL) -> Self? {
            let path = bundle.appending(path: "Contents/MacOS/cape").path
            let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  let slices = MachOImports.architectures(from: file) else { return nil }
            switch slices.sorted() {
            case ["arm64", "x86_64"]: return .universal
            case ["arm64"]: return .arm64
            case ["x86_64"]: return .x86_64
            default: return nil
            }
        }
    }

    static let set = AppRecipeSet(
        family: "so-cape-app",
        probes: Variant.allCases.map { variant in
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://cdn.cape.so/mac/latest.json")!,
                mode: .responseBody,
                versionPattern: #""version"\s*:\s*"([0-9]+\.[0-9]+\.[0-9]+)""#,
                downloadURL: URL(string: "https://cape.so/download"),
                changelogURL: notes,
                publishedAtPattern: #""date"\s*:\s*"([^"]+)""#,
                minimumSystemVersionPattern: #""minimum_system"\s*:\s*"([0-9]+(?:\.[0-9]+){0,2})""#,
                install: VendorInstallSpec(
                    urlSource: .versionTemplate(variant.archive("{version}")),
                    kind: .zip, checksumPattern: #""sha256"\s*:\s*"([0-9a-fA-F]{64})""#,
                    checksumFormat: .sha256Hex),
                variant: variant.rawValue)
        },
        changelogs: [
            // The highlights repeat selected changes. Read the full list
            // inside each article's sections, omitting the heading counters.
            ChangelogRecipe(
                bundleID: bundleID, source: notes,
                entryPattern: #"<time\b[^>]*\bdateTime="(?<date>[0-9]{4}-[0-9]{1,2}-[0-9]{1,2})"[^>]*>[^<]*</time>\s*</a>\s*<span\b[^>]*>(?<version>[0-9]+\.[0-9]+\.[0-9]+)</span>"#
                    + #"(?:[^<]++|<(?!/article>|section\b))*+(?<body><section\b.*?)</article>"#,
                itemPatterns: [#"<li\b[^>]*>(?<item>.*?)</li>"#],
                channel: .stable,
                headingPattern: #"<section\b[^>]*>\s*<h3\b[^>]*>(?<heading>[^<]+)<span\b"#),
        ])

    // Scope the existing vendor probe to one release and one archive. In
    // particular, a sibling cannot replace a missing digest or minimum OS.
    static func releaseBody(from body: String, variant: String?) -> String? {
        guard let variant, let build = Variant(rawValue: variant),
              let root = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let version = root["version"] as? String,
              let minimum = root["minimum_system"] as? String,
              minimum.wholeMatch(of: /[0-9]+(?:\.[0-9]+){0,2}/) != nil else { return nil }
        let variants = root["variants"] as? [String: Any]
        let archive = build == .universal ? root : variants?[variant] as? [String: Any]
        guard let archive, archive["url"] as? String == build.archive(version),
              let digest = archive["sha256"] as? String,
              digest.wholeMatch(of: /[0-9a-fA-F]{64}/) != nil else { return nil }
        var fields = ["version": version, "minimum_system": minimum, "sha256": digest]
        fields["date"] = root["date"] as? String
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
