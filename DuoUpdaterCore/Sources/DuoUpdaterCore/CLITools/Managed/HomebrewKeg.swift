import Foundation

/// The owner's D5.1, shared: a manager's program is a Homebrew keg's when its
/// link resolves to one of the files the formula itself ships —
/// `<prefix>/Cellar/<formula>/<version>/<one of paths>` — and the keg holds
/// its `INSTALL_RECEIPT.json`. No other file under the keg counts.
enum HomebrewKeg {

    /// The name Brew uses to update the installed formula, and the
    /// version without the keg revision (e.g. "1.18.4" from `1.18.4_1`).
    struct Installation {
        let formula: ManagedRoot.Binary.HomebrewFormula
        let version: String
    }

    static func installation(
        of resolved: String, prefix: String, formula: String, paths: [[String]], contents: (String) -> Data?
    ) -> Installation? {
        let root = URL(fileURLWithPath: prefix).pathComponents
        let components = URL(fileURLWithPath: resolved).pathComponents
        guard components.count > root.count + 3, Array(components.prefix(root.count)) == root,
              components[root.count] == "Cellar", components[root.count + 1] == formula,
              paths.contains(Array(components.dropFirst(root.count + 3)))
        else { return nil }
        let keg = NSString.path(withComponents: Array(components.prefix(root.count + 3)))
        guard let receipt = contents(keg + "/INSTALL_RECEIPT.json") else { return nil }
        let json = (try? JSONSerialization.jsonObject(with: receipt)) as? [String: Any]
        let source = json?["source"] as? [String: Any]
        let tap = source?["tap"] as? String
        let name = tap.flatMap { $0.isEmpty || $0 == "homebrew/core" ? nil : "\($0)/\(formula)" } ?? formula
        var version = components[root.count + 2]
        if let underscore = version.lastIndex(of: "_"), version[version.index(after: underscore)...].allSatisfy(\.isNumber) {
            version = String(version[..<underscore])
        }
        return Installation(formula: ManagedRoot.Binary.HomebrewFormula(name: name, prefix: prefix), version: version)
    }
}
