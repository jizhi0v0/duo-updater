# Clash Party

> 2026-12-12 · G · GitHub 正式版 PKG

## 分发与副本

[官方下载](https://github.com/mihomo-party-org/clash-party/releases)同时发布 `clash-party` 和旧称 `mihomo-party`，Mac 分为常规与 Catalina、arm64 与 x64。[2.0.5 的内置更新器](https://github.com/mihomo-party-org/clash-party/blob/v2.0.5/src/main/resolve/autoUpdater.ts)在 Apple 芯片 macOS 15 及以上使用常规 arm64 PKG。官方 1.9.2、2.0.4、2.0.5 及 dev 2.0.5-d1207.8ca2886 真包均为 `party.mihomo.app`，Team `489PDK5LP3`。正式版包内短版本、构建号与发布版本相同。

## 更新检测与日志

- 113 个正式发布标签均符合 v 加点分数字版本，另一个 `dev` 标签重复使用。正式版只读 GitHub 正式发布，完整匹配版本，排除预发布、校验文件、旧称别名及 Catalina 包。
- [dev 对应源码](https://github.com/mihomo-party-org/clash-party/blob/8ca2886/src/main/resolve/autoUpdater.ts)同样从 `releases/latest` 检查新正式版，比较时去掉开发后缀。[构建脚本](https://github.com/mihomo-party-org/clash-party/blob/8ca2886/scripts/version-utils.mjs)在正式版号后附加月日和 git 短哈希。Duo 将这一组识别为 dev，隔离正式版。dev 标签滚动覆盖，日期不含年份，同日哈希也无法排序，暂不提供 dev 对 dev 更新。
- GitHub 发布正文为原生日志来源。

## 历史与实测

2026-12-12 在 Apple Silicon macOS 27.2 VM 用 `pkgutil --check-signature` 检查并展开上述官方 PKG，逐个对应用运行 `channel-verify`。接入前无更新源。
开发版首次按默认规则检查时被错误地提示从 2.0.5-d1207.8ca2886 更新至 2.0.5。按构建脚本识别开发版后，同一包判为 dev，未收到正式版推荐。2.0.4 正式版检出 2.0.5，日志面板显示 35 项。

## 夜扫覆盖

同一 VM 按 `party.mihomo.app` 筛选，`duo verify` 正式版规则通过，`duo verify-install --full` 校验 246.1 MB 的 2.0.5 arm64 PKG 通过，签名团队与应用一致。

## 一键安装

[安装器配置](https://github.com/mihomo-party-org/clash-party/blob/v2.0.5/electron-builder.yml)固定目标，不允许改目录。仅 `/Applications/Clash Party.app` 可交给系统安装器，旧称 Mihomo Party 或用户目录等位置保留更新检测，不能直接覆盖。VM 已验证 2.0.5 PKG 签名、公证及展开后的应用，未执行安装器或更改系统服务。

### 安装包架构

2026-12-12 在同一 VM 复核官方 2.0.5 常规 arm64 PKG。SHA-256 与 GitHub 一致，签名和公证通过。展开后 Distribution 声明 `hostArchitectures="arm64"`，主程序的 Mach-O 架构也是 arm64。GitHub 规则限定常规 arm64 文件名。现有 `--pkgarch` 只扫描 Vendor，单架构声明会触发警告，而这正是此分架构包的预期值。整包夜扫仍校验 PKG，未执行安装。
