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

### 官方安装器升级与重启（2026-12-27）

在独立的 Apple Silicon macOS 27.2 干净虚拟机中，官方 1.1.1008 安装器将输入法装到 `/Library/Input Methods/iFlytekIME.app`，所有者为 root。启用输入源并选中讯飞拼音后，关于页有一次检查更新提示“当前版本已经是最新了”，同期官网清单返回 1.1.1012。启动 1.1.1008 时系统曾提示阻止修改 App，测试未授予 App 管理权限或额外访问权限。

关闭拼音云输入并开启“中文时使用英文符号”后，逐段选词让输入法学会一个起初并非首选的合成词。重打后该词排在首位，可在 TextEdit 中提交。保持讯飞拼音选中，用官方 1.1.1012 安装器升级。旧进程先退出，厂商注册时替换应用，回到编辑器后新进程映射的是磁盘上的 1012 可执行文件。两版安装后的输入法均通过严格签名验证和 Gatekeeper 检查。

升级后及虚拟机重启后，合成词仍为首选且能上屏，拼音云输入仍关闭，英文标点设置保留，实际提交的逗号为 ASCII `,`。沙盒限制了验证工具读取容器，未逐文件比对。此次升级由厂商安装器完成，Duo 未执行恢复。

在 1.1.1008 关于页取消勾选用户体验计划后，升级到 1.1.1012 首次打开关于页时又显示勾选。再次取消并重启后仍未勾选。仅凭界面状态无法判断原因或是否发送了数据。
