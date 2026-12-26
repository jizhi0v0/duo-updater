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

仅覆盖官网公开稳定版。未确认独立测试渠道或另一个历史 Bundle ID。

## 手动下载

继续打开[官网 Mac 下载页](https://srf.baidu.com/input/mac.html)。检测用的临时重定向地址不交给用户。
厂商没有随公开入口提供交互安装器所需的 SHA-256。Duo 不启动安装器，不替换嵌套应用，不改变输入源。
未确认可独立应用的更新包、差分包或客户端缓存路线。

## Changelog

旧日志标题与实际构建不符，未核实对应当前构建的公开更新说明。

## 夜扫覆盖

`duo verify --vendor --only com.baidu.inputmethod.BaiduIM` 检查 `vendor:com.baidu.inputmethod.BaiduIM:stable`。未声明安装路线，不做安装包夜扫。

## 真包验证

- 2026-12-12，Apple Silicon macOS 27.2 VM 核对了旧 DMG 中的 BaiduIM.app，Team 为 `738UU3Y57V`，最低系统 10.9。
- 2026-12-27，官网 ZIP 返回 206 并支持首尾分段请求。Duo 的 Vendor 探针从该归档读出 6.2 和 6.2.1.9。用合成安装记录核对，5.7.0.16、6.0.3.66、6.2.1.8 显示有更新，6.2.1.9 与 6.2.1.10 不提示升级。此项只验证版本检测和手动入口。
