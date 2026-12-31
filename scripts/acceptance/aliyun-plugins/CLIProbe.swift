import DuoUpdaterCore

public enum AliyunCLIProbe {
    public static func check(_ provider: ManagedProvider) async throws {
        let inventory = await CLIToolRows.scan([provider])
        let checked = await CLIToolRows.check([provider]).map(CLIToolRows.Row.init)
        for rows in [inventory, checked] {
            let single = rows.filter { $0.item == "aliyun-cli-example" }
            guard case .failure = Inventory.select([], tools: single, matching: ["aliyun-cli"]) else { fatalError() }
            for query in ["aliyun-cli-example", "aliyun/aliyun-cli-example"] {
                let selection = try Inventory.select([], tools: rows, matching: [query]).get()
                precondition(selection.tools.count == 1 && selection.tools[0].manager == "aliyun")
                precondition(selection.tools[0].item == "aliyun-cli-example" && selection.tools[0].installedVersion == "1.0.0")
            }
        }
        let plan = CLIToolRows.plan(checked)
        precondition(plan.skip.isEmpty && plan.run.count == 1)
        precondition(plan.run[0].oneClick?.arguments == ["plugin", "update", "--name", "aliyun-cli-example"])
        precondition(checked.first?.canUpdate == true && checked.first?.latestVersion == "1.1.0")
    }
}
