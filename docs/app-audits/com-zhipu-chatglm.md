# 智谱清言

## 覆盖范围

[官网](https://chatglm.cn/)的桌面客户端使用 `com.zhipu.chatglm`。[Homebrew chatglm](https://formulae.brew.sh/cask/chatglm) 提供相同的 Universal DMG，受 Homebrew 管理的副本由其自身接管。当前 Mac 版最低系统为 12.0，未见按 macOS 版本、授权或硬件另分发布轨。相邻的 `beta-mac.yml` 与 `alpha-mac.yml` 均返回 404。

## 更新检测与一键安装

应用的 `app-update.yml` 采用 generic provider，基址末尾的 `windows` 是平台共用目录。[Mac 正式版清单](https://sfile.chatglm.cn/apk/xinyu/windows/latest-mac.yml) 同时列出 Universal ZIP 和 DMG，并为各自提供 SHA-512。Duo 沿用通用 Electron 源，读取公开清单版本，选择 ZIP，核对该条目的摘要和签名身份。清单未给出独立差分包。

## Changelog

公开清单只有发布日期，无正文。未找到按 Mac 客户端版本列出的公开日志。

## 真包验证

2026-12-13，Apple Silicon macOS 27.2 VM 验证 Universal DMG 2.0.9（构建 2.0.9），Developer ID Team 为 `8A5X4JJ39T`。深度严格验签和公证通过。`channel-verify --expect stable` 实测命中 Electron，选择 `chatglm_2.0.9_darwin_universal.zip`，判为最新，日志面板无版本说明。本次清单含 `stagingPercentage: 20`。Duo 显示公开清单版本，不代表该设备已获厂商自动推送。

## 夜扫覆盖

`AuditedUpdateFeeds` 登记 `electron:com.zhipu.chatglm:stable`，由 `duo verify-install --full --only com.zhipu.chatglm` 检查 `install:electron:com.zhipu.chatglm:stable`。
