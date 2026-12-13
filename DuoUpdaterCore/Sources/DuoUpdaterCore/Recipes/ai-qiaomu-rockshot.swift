import Foundation

enum ai_qiaomu_rockshot {
    // History: docs/app-audits/ai-qiaomu-rockshot.md#历史与实测
    static let set = AppRecipeSet(
        family: "ai-qiaomu-rockshot",
        // Use the vendor's release sections instead of the CSS-prefixed appcast notes.
        changelogs: [
            ChangelogRecipe(
                bundleID: "ai.qiaomu.rockshot",
                source: URL(string: "https://api.github.com/repos/joeseesun/rockshot/releases?per_page=40")!,
                mode: .json, channel: .stable, structuredFormat: .gitHubReleases,
                skipSections: [
                    "Checksum", "校验 · Checksum", "校验与增量更新 / Verification & Delta",
                    "校验信息", "校验信息 (Verification)", "校验和（SHA-256）",
                    "下载与校验 / Downloads & Verification", "安装与校验 · Install & Verification",
                ],
                tagPattern: #"^v([0-9]+(?:\.[0-9]+){2})$"#),
        ])
}
