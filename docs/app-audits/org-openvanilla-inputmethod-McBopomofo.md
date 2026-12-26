# 小麥注音 McBopomofo

## 分发与更新入口

- 稳定版以 `org.openvanilla.inputmethod.McBopomofo` 分发。作者的 GitHub Release 列出签名安装器 ZIP，API 的同一个 asset 给出 SHA-256。[正式版发布](https://github.com/openvanilla/McBopomofo/releases)
- 厂商安装器的目标固定为当前用户的 `~/Library/Input Methods/McBopomofo.app`。灰色 Update 仅向该标准路径中的厂商签名副本开放交接。系统级和改名副本仍可查看版本和厂商发布页。[厂商安装器源码](https://github.com/openvanilla/McBopomofo/blob/3.1.1/Source/Installer/AppDelegate.swift)
- Duo 下载 ZIP、验证摘要和安装器签名后在用户会话打开安装器。用户在厂商界面确认安装，输入法注册及 macOS 的输入源授权由厂商和系统处理。自动更新和 Update All 跳过交接。
- 可识别的 Homebrew 管理副本沿用 Brew 路径。[Homebrew cask](https://formulae.brew.sh/cask/mcbopomofo)

## 安装器交接与用户词库

Duo 交接的是 `org.openvanilla.McBopomofo.McBopomofoInstaller`。安装器的签名 ID、团队和短版本都必须符合本次发布。即使在取消后再次打开，Duo 也会重新检查目标路径、现有副本的签名和版本，以及暂存安装器的指纹。打开安装器只表示已交接。需要重新扫描目标副本，才能确认升级是否完成。

[3.1.1 安装器源码](https://github.com/openvanilla/McBopomofo/blob/3.1.1/Source/Installer/AppDelegate.swift#L136-L226)显示，用户确认覆盖时，安装器会先把旧应用移到废纸篓，再按进程名强制停止 `McBopomofo`，随后复制并注册输入法。进程名无法区分不同位置的同名副本。Duo 的路径检查只限定交接目标，不会改变安装器如何停止进程。

[默认词库目录](https://github.com/openvanilla/McBopomofo/blob/3.1.1/Source/Preferences.swift#L497-L504)是 `~/Library/Application Support/McBopomofo`，用户也可改用[自定义目录](https://github.com/openvanilla/McBopomofo/blob/3.1.1/Source/LanguageModelManager.mm#L419-L436)。小麥注音读取 `data.txt`，传统注音读取 `data-plain-bpmf.txt`。验证升级时要按实际模式和目录检查短语，并在编辑器中提交。此交接不创建 Duo 更新前备份，原词库继续可用也不能证明 Duo 执行过恢复。

## 版本、日志与夜扫

[厂商更新元数据](https://mcbopomofo.openvanilla.org/updates/Info.plist)在本次核对时包含 3.1.1 的繁体中文和英文摘要，但其 `CFBundleVersion` 为 1，实际应用构建号为 2510。Duo 从 [GitHub 最新正式版](https://api.github.com/repos/openvanilla/McBopomofo/releases/latest)安装包文件名读取短版本。两个内层应用的 `channel-verify` 都显示没有发布说明。

版本夜扫记录为 `vendor:org.openvanilla.inputmethod.McBopomofo:stable`。安装包夜扫记录为 `install:vendor:org.openvanilla.inputmethod.McBopomofo:stable`，检查交接用的安装器身份，不能证明厂商已完成安装。

## 历史与实测

- 2026-11-22，官网 Release 3.1.1 的 ZIP 内签名安装器为 `org.openvanilla.McBopomofo.McBopomofoInstaller`，Team ID 为 `JK5M8ENA23`。最近十二个公开 GitHub Release 均为稳定发行。
- Apple Silicon macOS 27.2 VM，以厂商安装器从用户级 3.1 升级到 3.1.1。macOS 对输入源变更要求确认。完成后输入法可用，实际进行了注音输入。此处记录直接运行厂商安装器的实测。
- 2026-12-27，核对 [3.1](https://github.com/openvanilla/McBopomofo/releases/tag/3.1) 和 [3.1.1](https://github.com/openvanilla/McBopomofo/releases/tag/3.1.1) 的 ZIP。两份 SHA-256 均与对应发布文件一致。安装器和内层应用均通过严格签名验证，团队均为 `JK5M8ENA23`，两版的内外层版本分别为 3.1（2496）和 3.1.1（2510）。用 3.1.1 的发布记录校验安装器指纹时，当前安装器通过，签名有效的 3.1 安装器被拒绝。
- 同日使用实际发布记录和合成的非 Homebrew 安装记录复核。3.1 的用户标准路径、系统路径和改名副本都检测到更新，仅第一种允许交接。三种位置的 3.1.1 均未提示更新。此项未启动安装器。
