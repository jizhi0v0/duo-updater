import Foundation

/// The official install script asks uv for the default Git branch. PyPI and
/// the tagged releases can lag that branch, so read the package's version
/// from the same Python file setuptools uses when it builds the tool.
enum FreehandGitRelease {
    static let package = "freehand-ai"
    static let origin = "https://github.com/microsoft/FreeHand"
    static let notes = ManagedItem.NotesSource.gitHubReleases(owner: "microsoft", repo: "FreeHand", tagPrefix: "")

    static func followsDefaultBranch(_ receipt: UvToolReceipt?, tool: String) -> Bool {
        guard tool == package, let receipt else { return false }
        return receipt.requirement.name == package && receipt.gitURL == origin
            && receipt.request == nil && !receipt.hasOverride
    }

    static func latest() async -> String? {
        let url = URL(string: "https://raw.githubusercontent.com/microsoft/FreeHand/HEAD/src/freehand/__init__.py")!
        var request = URLRequest(url: url)
        request.cachePolicy = URLRequest.versionFeedCachePolicy
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.updates.countedData(for: request, purpose: .versionCheck),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return version(in: String(decoding: data, as: UTF8.self))
    }

    static func version(in initializer: String) -> String? {
        guard let match = initializer.firstMatch(of: #/(?m)^__version__[ \t]*=[ \t]*"([A-Za-z0-9.!+_-]+)"[ \t]*$/#)
        else { return nil }
        let version = String(match.1)
        return PythonVersion(version) == nil ? nil : version
    }
}
