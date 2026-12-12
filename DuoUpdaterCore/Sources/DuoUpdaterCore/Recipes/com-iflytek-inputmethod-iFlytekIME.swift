import Foundation

enum com_iflytek_inputmethod_iFlytekIME {
    static let bundleID = "com.iflytek.inputmethod.iFlytekIME"

    static let set = AppRecipeSet(
        family: "com-iflytek-inputmethod-iFlytekIME",
        probes: [
            // The interactive installer lacks the SHA-256 required for handoff.
            VendorProbeRecipe(
                bundleID: bundleID,
                url: URL(string: "https://imeclient.openspeech.cn/open-platform/official-downloads")!,
                mode: .responseBody,
                versionPattern: #""operatingSystem"\s*:\s*"macos"\s*,\s*"distribution"\s*:\s*"default"\s*,\s*"architecture"\s*:\s*"default"\s*,\s*"channel"\s*:\s*"default"\s*,\s*"version"\s*:\s*"([0-9]+(?:\.[0-9]+)+)"[^{}]*?"available"\s*:\s*true\b"#,
                downloadURL: URL(string: "https://srf.xunfei.cn/")),
        ])
}
