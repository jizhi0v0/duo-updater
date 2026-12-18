# Retty

2026-12-18 核对[官方仓库](https://github.com/qiudaomao/Retty)和[发布记录](https://github.com/qiudaomao/Retty/releases)。这是 Rex 客户端，更新目标仅为 Retty.app。

## 覆盖与真包

v0.1.0 到 v0.1.8 共九个正式版，每版仅一个 macOS 资产 `Retty-macos-arm64.tar.gz`。未发现独立测试轨、旧 ID、其他官方 Mac 发行渠道或分系统包。排除 Linux、Windows 和校验文件。

首版与最新版的归档 SHA-256 均与 GitHub 资产摘要一致。两包均为 arm64、最低 macOS 13，标识符 `com.retty.app`，无 SUFeedURL。签名为 ad-hoc，无 Team ID，严格深度验签通过。按短版本比较，构建号均为 1。

解包后执行 `swift run --package-path application-test channel-verify <Retty.app> --expect stable`，两包均匹配 stable。接入前 0.1.0 为 unknown，接入后 GitHub 返回 0.1.8 和对应 macOS 下载地址，0.1.8 自检已最新。

## 安装与日志

一键更新须开启摘要安装选项，使用 GitHub 资产 SHA-256 和现有身份检查。默认可用[内置更新器](https://github.com/qiudaomao/Retty/blob/v0.1.8/src/updater.rs)。它下载整包后直接进入安装流程，未发现差分或可复用的待安装包。

九版正文均只有 Full Changelog 比较链接，无可分组的更新条目。保留 GitHub 原文，实测 `changelog pane  raw inline notes, 78 chars, no structure`。

## 夜扫

GitHub 注册表自动枚举 `github:qiudaomao/Retty:stable`，安装资产规则同时进入 `install:github:qiudaomao/Retty:stable`，无需单列通用 feed。
