# SteerMouse

## 分发和更新渠道

- Plentycom 的英文下载页同时列出当前版本、版本化 DMG 和历史条目。官网独立应用用 `CFBundleVersion` 比较，以免短版本末尾括号内的修订编号参与比较。安装前核对签名包内的 build。
- 5.7 起以独立应用发布，5.6.x 及更早发行形态是 System Settings 偏好设置面板。老面板由厂商的安装流程升级为独立应用。当前配方匹配 `jp.plentycom.app.SteerMouse` 应用。
- Homebrew `steermouse` 继续由实际安装来源决定更新路径。

[下载、系统要求和日志](https://www.plentycom.jp/en/steermouse/download.php)

## 历史与实测

2026-12-03 复核官网 5.8.2 和 5.8.3。两个独立 App 都是 universal，Team 为 `UHEB36849R`，严格签名和 Gatekeeper 公证通过。营销字段分别为 `5.8.2(0964)`、`5.8.3(0A13)`，build 字段分别为 `5.8.2`、`5.8.3`。

在 Apple Silicon macOS 27.2 VM 用签名 Release CLI 将 5.8.2 原地升至 5.8.3。升级后复查为最新，严格签名和 Gatekeeper 公证通过。启动新版观察到 Manager 进程。VM 未测试物理鼠标按键，也未在 macOS 27.3 复验权限。生产日志读取 40 个版本条目，5.8.3 有两条。

## 夜扫覆盖

- `vendor:jp.plentycom.app.steermouse:stable` 检查官网正式版，`install:vendor:jp.plentycom.app.steermouse:stable` 检查该版本的 DMG。
- `changelog:jp.plentycom.app.SteerMouse:-` 检查英语版发布历史。

用同一签名 CLI 的 `duo verify --only jp.plentycom.app.steermouse` 和 `duo verify-install --only jp.plentycom.app.steermouse --full` 通过当前源、结构化日志和 5.8.3 DMG 检查。
