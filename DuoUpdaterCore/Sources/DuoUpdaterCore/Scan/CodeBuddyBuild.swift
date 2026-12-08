import Foundation

enum CodeBuddyBuild {
    static func version(in bundleURL: URL) -> String? {
        let url = bundleURL.appendingPathComponent("Contents/Resources/app/product.json")
        guard let data = try? Data(contentsOf: url),
              let product = try? JSONDecoder().decode(Product.self, from: data)
        else { return nil }
        // Older CN bundles state only genieVersion. Its numeric prefix orders
        // them before newer product versions and is independent of VS Code's version.
        return product.genieUpdateVersion ?? product.genieVersion
    }

    private struct Product: Decodable {
        let genieUpdateVersion: String?
        let genieVersion: String?
    }
}
