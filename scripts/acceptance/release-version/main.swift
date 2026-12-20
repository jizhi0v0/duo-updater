import Foundation

let version = "0.5.50"
let build = "182"

func matches(_ info: [String: Any], id: String) -> Bool {
    info["CFBundleIdentifier"] as? String == id &&
    info["CFBundleShortVersionString"] as? String == version &&
    info["CFBundleVersion"] as? String == build
}

let bundle = Bundle.main
guard let resources = bundle.resourceURL,
      let app = NSDictionary(contentsOf: resources.appendingPathComponent("Product.plist")) as? [String: Any],
      let helper = CFBundleCopyInfoDictionaryForURL(
        bundle.bundleURL.appendingPathComponent("Contents/MacOS/DuoUpdaterHelper") as CFURL
      ) as? [String: Any],
      matches(app, id: "com.duoupdater.app"),
      matches(helper, id: "com.duoupdater.helper") else { fatalError("Unexpected Release metadata") }
print("CASE release-targets")

var stale = app
stale["CFBundleShortVersionString"] = "0.5.49"
var previous = helper
previous["CFBundleVersion"] = "181"
guard !matches(stale, id: "com.duoupdater.app"),
      !matches(previous, id: "com.duoupdater.helper") else { fatalError("Accepted stale metadata") }
print("CASE reject-stale-version")

for language in ["en", "de", "es", "fr", "it", "ja", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"] {
    let file = resources.appendingPathComponent("notes/\(language).md")
    let notes = try String(contentsOf: file, encoding: .utf8)
    let sections = notes.components(separatedBy: "\n## ")
    guard sections.count > 2, sections[1].hasPrefix(version + "\n"),
          sections[1].contains("\n- "),
          sections[2].hasPrefix("0.5.49\n") else { fatalError("Wrong notes for \(language)") }
}
print("CASE localized-notes")
