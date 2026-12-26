# Notepad--

`www.itdp.cn` 独立版取 [正式发布](https://github.com/cxasm/notepad--/releases) 的 notepad-v 标签。只比较 CFBundleShortVersionString，不把文件名末尾的系统版本当作应用版本。仅提醒，打开 GitHub 发布页。

## 历史与实测

2026-12-25，Apple Silicon macOS 27.2 VM。ARM64 DMG 摘要与 GitHub 一致。3.9.2 包内实际为 3.9.1，3.9.3 包内为 3.9.3，均无 CFBundleVersion。两份均为临时签名，标识 Notepad-- 与包 ID 不符，严格验签报告资源缺失，不能仅凭发布摘要安装。旧版检出 3.9.3，安装请求跳过。
