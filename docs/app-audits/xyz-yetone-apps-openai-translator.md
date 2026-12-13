# NextAI Translator

## 覆盖清单

[上游更名说明](https://github.com/nextai-translator/nextai-translator)确认 OpenAI Translator 已改名。
首批支持 Apple Silicon 的 Universal DMG 0.0.18 仍使用相同 ID，build 为 `20230312.092842`，
无 Team，严格签名验证失败。这类副本按 short version 检测，安装仍受签名门控，需手动换到正式签名版。
0.6.22、0.6.83 和 0.6.84 的 short version 与 build 相等，Team 一致。

[源配置](https://github.com/nextai-translator/nextai-translator/blob/main/src-tauri/tauri.conf.json)
指向 GitHub Release 的 `latest.json`。官方[发布脚本](https://github.com/nextai-translator/nextai-translator/blob/main/.github/workflows/release.yaml)
构建 aarch64 桌面版。Duo 取独立 DMG，跳过浏览器扩展、PopClip 插件及 Tauri 的自更新归档。
真实旧包运行 `feed-discover` 未发现 Sparkle、Electron 或 MyGo 源。

本次核对 [GitHub Releases](https://github.com/nextai-translator/nextai-translator/releases) 共 269 条，未见标为预发布的 Mac DMG。
直接下载的 `xyz.yetone.apps.openai-translator` 使用正式轨，完整匹配 `v` 加点分数字，不把带 beta 或 RC 后缀的标签识别为正式版。
有商店收据或包管理器归属的副本沿用现有来源优先级。

## 一键安装和夜扫

- 发布目标是公开正式版，非设备灰度分配。选择 `NextAI.Translator_0.6.84_aarch64.dmg`，arm64，实测最低系统 10.13。
- 0.6.83 → 0.6.84 的 short version 和 build 各自相等，均通过严格签名和公证，Team 为 `LY7MVTUDZG`。
- 实包 SHA-256 与 GitHub 公布的摘要一致，0.6.84 为 `273f2618bbca83fb301f2be3892b9001f33c6edaad70223bc7577b33a350b692`。
- GitHub 规则由夜扫直接枚举，版本与整包分别是 `github:nextai-translator/nextai-translator:stable` 和 `install:github:nextai-translator/nextai-translator:stable`。
- Duo 直接下载完整 DMG。发布页没有为这条路径提供差分包，不复用应用自更新器的缓存。

## 历史与实测

### Changelog

2026-12-13，真实 `NextAI.Translator_0.6.83_aarch64.dmg` 经 `channel-verify --expect stable` 命中 GitHub，
提示升级至 0.6.84。发布说明为普通列表，没有独立章节标题。

```text
changelog pane  source structured: 1 entries; newest 0.6.84: 3 items, headings []; first items ["Desktop: a failed request now shows its ", "Desktop: request errors no longer includ", "Desktop: "Type the translation into the "]
```

## VM 升级验证

2026-12-13 至 14 日，Apple Silicon macOS 27.2，签名 Release CLI，0.6.83 → 0.6.84。
关闭应用时 `duo check` 提示更新，`duo install` 完成后仍未运行，再查已是最新。
重新装回旧包，启动后升级，通过 `duo restart` 更换进程，观察 10 秒未回退。两轮均保留旧版备份，新版严格验签与公证通过。
NextAI Translator 首次后台启动后未响应正常退出请求，Duo 保留原进程。使用前台启动的旧包复测后，直接重启成功。

运行轮在本应用的缓存和支持目录中未发现新增的大于 8 MiB 的安装包。实测本轮下载 21,878,139 字节，不复用Tauri 自更新归档。
