# 百度输入法

## 更新检测与覆盖

2026-12-27 复核[官网 Mac 升级日志](https://srf.baidu.com/input/mac_update.html)。首项仍标作 V6.0.4，链接却是会原地更新的 [BaiduIMInstaller.zip](https://srf.baidu.com/?c=j&e=pkg&path=/imeres/imeres/ime-res/guanwang/dl/online/BaiduIMInstaller.zip)。旧版下载入口 `?c=j&e=d&platform=mac` 仍跳到 6.0.3.66 的 DMG，用它判断最新版会漏报。

Duo 对滚动 ZIP 的公开链接发 HEAD，再按字节范围读取
`BaiduIMInstaller.app/Contents/Resources/BaiduIM.app/Contents/Info.plist`。
只有内层 ID 为 `com.baidu.inputmethod.BaiduIM`、短版本是两段数字、构建号是四段数字且前两段与短版本一致时才接受。
例如短版本为 `6.2` 时，`6.2..9` 和 `6.3.1.9` 都会导致检测失败。
检测不需要下载整个安装包。归档无法读取时本轮检测失败，不回退到页面标题或旧 DMG。
对用户显示的是内层短版本，比较使用完整构建号，同一短版本下的重发也能区分。

| 已核对的官网包 | 内层短版本 | 内层构建号 |
|---|---|---|
| 历史 DMG | 5.7 | 5.7.0.16 |
| 旧下载入口 DMG | 6.0 | 6.0.3.66 |
| 当前滚动 ZIP | 6.2 | 6.2.1.9 |

未发现另一历史 ID。客户端还提供过标为内测的 6.2.1.23，与官网版共用 ID 和团队。Duo 只读取官网公开稳定包，不调用客户端更新或取用缓存。已装 6.2.1.23 时不会降至官网 6.2.1.9。未确认能长期区分这两条发行路线的本地标记。

## 一键更新

仅允许标准路径 `/Library/Input Methods/BaiduIM.app` 的真实副本。其他路径、链接到别处的副本以及版本字段缺失或不一致的副本均不开放一键安装。手动入口保留[官网 Mac 下载页](https://srf.baidu.com/input/mac.html)。

1. 安装时重新请求官网 ZIP，核验外层 `BaiduIMInstaller.app` 签名标识 `com.baidu.baiduiminstaller`、Developer ID 团队 `738UU3Y57V` 及已装副本的签名要求，不运行安装器。
2. 直接取 `Contents/Resources/BaiduIM.app` 目录，拒绝链接跳转。内层仍须通过签名、团队和 Bundle ID 校验。若官网在检测后重发，短版本或完整构建号与检测结果不一致则停止安装。
3. 写入前复核已装版本和进程状态，要求四段构建号严格递增，输入法及包内服务已退出。管理员授权后在同一目录暂存并验证整包，原子交换两个应用目录，保持输入源路径不变。交换前后分别检查应用目录和 `Contents` 的文件身份。包内系统服务以 root 运行，新文件必须由 root 持有且普通用户不可写。Duo 不改写厂商 LaunchAgent、LaunchDaemon 或系统启动约束，不手动重载服务。

备份与恢复覆盖当前用户已有的 `~/Library/Application Support/BaiduInput` 和 `~/Library/Preferences/com.baidu.inputmethod.BaiduIM.plist`。未确认独立差分包。

## Changelog

旧日志标题与实际构建不符，未核实对应当前构建的公开更新说明。

## 夜扫覆盖

`duo verify --vendor --only com.baidu.inputmethod.BaiduIM` 检查 `vendor:com.baidu.inputmethod.BaiduIM:stable`。安装路线由 `duo verify-install --only com.baidu.inputmethod.BaiduIM` 自动纳入，核验两层签名、内层身份及版本。首次身份和安装基线由夜扫维护。

## 真包验证

- 2026-12-12，Apple Silicon macOS 27.2 VM 核对了旧 DMG 中的 BaiduIM.app，Team 为 `738UU3Y57V`，最低系统 10.9。
- 2026-12-27，官网 ZIP 返回 206 并支持首尾分段请求。Duo 的 Vendor 探针从该归档读出 6.2 和 6.2.1.9。用合成安装记录核对，5.7.0.16、6.0.3.66、6.2.1.8 显示有更新，6.2.1.9 与 6.2.1.10 不提示升级。此项只验证版本检测和手动入口。
- 2027-01-01，官网 HTTPS 重定向后 ZIP 为 76,115,988 字节。外层短版本 6.2.1.9、构建号 6020109。内层短版本 6.2、构建号 6.2.1.9。两层均通过 `codesign --verify --strict --deep`，团队均为 `738UU3Y57V`。旧 DMG 安装器的同一相对路径仍为 6.0.3.66。

## 早期虚拟机模拟轮换

Apple Silicon、macOS 27.2。用官方安装器安装 6.0.3.66，正常重启确认服务成功。切至 ABC 并退出输入法后，用获授权的管理员终端在真实安装目录模拟替换为官网 6.2.1.9。外壳 inode 不变，外壳及新 Contents 均为 root:wheel 0755，签名复核通过。此次模拟未运行 Duo 产品安装流程，不能替代产品验收。

`com.baidu.baiduService` 每 120 秒执行一次，两版服务的签名标识不同。轮换前运行 11 次，最近退出码为 0。轮换后未重启、重载或手动拉起服务。

| 自然周期 | 观察 |
|---|---|
| 第 12 次 | 旧约束拒绝新版，`OS_REASON_CODESIGNING`，出现 `needs LWCR update` |
| 第 13 次 | 系统自动更新签名约束，与新服务标识一致，退出码 0 |
| 第 14 次 | 再次按时启动并退出，退出码 0 |

三轮都保留 `managed LWCR` 和 `has LWCR`。随后切回百度拼音，主进程映射的文件与新版可执行文件 inode 一致，测试短语仍为第三候选，QuickTip 保持关闭。厂商客户端从 6.0.3.66 升至 6.2.1.23 也观察到首轮失败、后两轮成功。此结果限于上述系统和构建组合，其他系统的恢复时机尚未验证。

## 整包交换验证

2027-01-01，在同一 macOS 27.2 测试环境运行签名 Release CLI。旧实现通过了管理员认证，但 macOS 应用管理阻止了提权进程写入包内的 `Contents`。旧应用和词库未变。百度的系统服务以 root 运行，不能沿用其他输入法的普通用户可写目录。

随后用同一提权脚本模拟在原路径交换整包。新应用目录与 `Contents` 的文件身份均和暂存副本一致，签名有效，属主和权限为 root:wheel 0755。未重新注册输入源或重启系统即可在文本编辑中切回百度拼音，第三候选的测试短语可以上屏，QuickTip 保持关闭。这个结果仅证明整包交换方案可行。

## 产品实测

2027-01-01，Apple Silicon macOS 27.2 VM，签名 Release CLI 从官方安装的 6.0.3.66 更新到官网 6.2.1.9，报告 1 项安装成功、0 项失败。签名哈希与官网内层相符，应用及 Contents 为 root:wheel 0755，未遗留暂存目录。一个备份通过校验。在文本编辑中可直接切回百度拼音并输入原有测试短语，进程映射与磁盘上的新版一致，QuickTip 保持关闭。系统未重启，后台服务首次周期因签名约束被拒，后两轮自然启动均正常退出。

降级需要另行看待。测试中用官方旧版安装器回装后，第二个周期仍出现签名约束更新失败。不能据升级结果承诺降级同样会在第二轮恢复。
