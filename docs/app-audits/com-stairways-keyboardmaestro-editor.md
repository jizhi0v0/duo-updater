# Keyboard Maestro

## 覆盖

官网直装 `com.stairways.keyboardmaestro.editor` 从 Stairways 归档取所在付费大版本的维护包。9、10、11 各自匹配安装版本，包名取同一行的链接。更早产品代的原生 ARM 包未发布。Mac App Store 的旧版本沿用商店管理。

安装保留 `NestedAppGuard`。厂商的手动流程要求退出 Editor 和 Engine 后换包，再打开 Editor 启动 Engine。当前 ZIP 只会按通用在位升级方式安装。

[厂商归档](https://files.stairways.com/keyboardmaestro/index.html) · [厂商升级说明](https://wiki.keyboardmaestro.com/manual/How_do_I#How_do_I_upgrade_Keyboard_Maestro) · [各大版本的系统要求](https://www.stairways.com/main/download)

## 历史与实测

2026-12-03 在 Apple Silicon macOS 27.3 检查 10.2、11.1、11.1.1。三组 universal ZIP 同 bundle ID 与同 Team `QMHRBA4LGH`，严格签名和 Gatekeeper 公证通过。11.1 的厂商文件名为 `keyboardmaestro-1110.zip`。Engine 位于 Editor 的 `Contents/MacOS` 中，随包带有升级辅助程序。

## 夜扫覆盖

每个版本代由 VendorProbe 配方自动枚举。安装目标为 `install:vendor:com.stairways.keyboardmaestro.editor:stable:v9`、`install:vendor:com.stairways.keyboardmaestro.editor:stable:v10` 和 `install:vendor:com.stairways.keyboardmaestro.editor:stable:v11`。各大版本的日志来源为对应版本的官方手册。
