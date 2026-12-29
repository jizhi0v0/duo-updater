import SwiftUI

extension WorkbenchWindowView.SidebarTab {
    func searchField(text: Binding<String>) -> AppSearchField {
        let prompt = switch self {
        case .apps, .rollback: String(localized: "Search apps")
        case .cli: String(localized: "Search tools")
        case .remote: String(localized: "Search remote packages")
        }
        return AppSearchField(text: text, prompt: prompt)
    }
}
