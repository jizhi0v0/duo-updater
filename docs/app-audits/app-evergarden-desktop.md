# Evergarden

Bundle ID `app.evergarden.desktop`，Developer ID Team `B2M668M9JM`。官方 [GitHub Releases](https://github.com/liliMozi/evergarden-releases/releases) 提供 macOS arm64 slim DMG。MyGo 运行时从包内读取 [官方 feed](https://assets.evergarden.day/updates/update-darwin-arm64.json) 和 Ed25519 公钥，提供签名增量补丁及完整 tar.gz。清单无内联说明，结构化日志读取 GitHub stable 发布正文。

## 夜扫覆盖

`mygo:app.evergarden.desktop` 验证公开 feed、归档可用性及签名公钥。该扫查验证最小的签名载荷，完整安装由 VM 更新检查覆盖。`changelog:app.evergarden.desktop:stable` 检查 GitHub 发布说明。

## 历史与实测

2026-12-10 检查 1.3.35、1.3.36 两份官方 DMG，标识、签名 Team、MyGo feed 和公钥一致。公钥为 `d7BgxIj8dw9y5EYGRkPcAb8YIWR8DX9T5r0vAOXKjH8=`。

Apple Silicon macOS 27.2 VM 从 1.3.35 原地更新到 1.3.36，使用官方签名增量补丁，下载 1,668,634 字节。
