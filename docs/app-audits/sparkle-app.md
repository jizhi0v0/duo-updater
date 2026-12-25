# Sparkle

`sparkle.app` 是 [xishang0128/sparkle](https://github.com/xishang0128/sparkle/releases) 的 Electron 应用。使用无前缀三段数字正式标签，排除 rolling。仅提醒，打开 GitHub 发布页。

## 历史与实测

2026-12-25，Apple Silicon macOS 27.2 VM。1.26.10、1.26.11 的 ARM64 PKG 摘要与发布记录一致，pkgutil 均报告无签名。包 ID 为 sparkle.app，目标为 /Applications/Sparkle.app。解包复制旧应用后检出 1.26.11，安装请求跳过，未执行安装脚本。PKG 不适用仅凭发布摘要的安装方式。
