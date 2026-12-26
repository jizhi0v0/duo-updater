# 讯飞输入法

## 更新检测与覆盖

[官网](https://srf.xunfei.cn/) 的下载组件读取[官方清单](https://imeclient.openspeech.cn/open-platform/official-downloads)。2026-12-27 复核时，清单只有一条 Mac 记录。Duo 选择 `operatingSystem=macos`、`distribution=default`、`architecture=default`、`channel=default` 且 `available=true` 的记录。当前版本为 1.1.1012，与安装副本的短版本比较。

2026-12-12 访问旧版网页的 1.1.1008 下载入口曾返回 403。此次已取得并检查 1.1.1008 的官方 ZIP。旧安装包用于核对兼容性，不作为最新版本的依据。尚未确认其他 Mac 发行轨道或历史 Bundle ID。

## 安装器身份与手动下载

两份 ZIP 的外层都是交互安装器 `com.iflytek.iFlytekIME.iFlytekIMEInstaller`，实际输入法位于安装器内的 `Contents/Resources/iFlytekIME.app`，ID 为 `com.iflytek.inputmethod.iFlytekIME`。两版内外层都通过了严格签名验证，签名团队均为 `QM72BQYUL3`。四个主程序均包含 arm64 和 x86_64 架构。

| 官网包 | 安装器与输入法短版本 | 两者构建号 | 两者最低系统 |
|---|---|---|---|
| 历史版 | 1.1.1008 | 1008 | macOS 10.15 |
| 当前版 | 1.1.1012 | 1012 | macOS 12.0 |

清单中的 `downloadUrl` 指向 ZIP，但该记录没有发布 SHA-256。手工检查已下载包的签名，无法替代每次交接都需要的厂商摘要。Duo 仅提供[官网手动下载](https://srf.xunfei.cn/)，不启动安装器、不单独复制内层输入法，也不会由此生成 Duo 回滚点。清单未提供差分包，客户端是否支持差分或缓存更新尚未核实。

## Changelog

公开清单没有对应 Mac 版本的更新说明。对两份内层应用运行 `channel-verify`，日志面板均显示没有发布说明。

## 夜扫覆盖

`duo verify --vendor --only com.iflytek.inputmethod.iFlytekIME` 检查 `vendor:com.iflytek.inputmethod.iFlytekIME:stable`。没有安装路线，不做安装包夜扫。检测到 ZIP 地址本身不足以授权安装器交接。

## 真包验证

- 2026-12-12，在 Apple Silicon macOS 27.2 VM 上核对了 1.1.1012 的内层应用。渠道为 stable，版本夜扫通过。
- 2026-12-27，使用官网清单和合成安装记录，分别检查系统输入法目录、用户输入法目录和用户目录下的改名副本。三种位置的 1.1.1008 均提示有更新，1.1.1012 均不提示更新。均未提供自动安装或安装器交接。
- 本次核对没有启动安装器。升级和重启后能否保留偏好、在编辑器中提交原有自定义短语，仍需通过厂商安装流程验证。
