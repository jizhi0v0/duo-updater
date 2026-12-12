# Itsycal

> 2026-12-12 · S · [官网](https://www.mowglii.com/itsycal/)正式版

## 分发与更新

[旧版 0.15.15](<https://d1w6hgnrqxn8i.cloudfront.net/Itsycal-0.15.15.zip>) 与 [新版 0.29.0](<https://d1w6hgnrqxn8i.cloudfront.net/Itsycal-0.29.0.zip>) 使用相同的 Bundle ID `com.mowglii.ItsycalApp`、Team `HFT3T55WND` 和 [Sparkle appcast](https://s3.amazonaws.com/itsycal/itsycal.xml)。公开 feed 没有独立的测试频道标签。同一更新源按系统分流。0.15.15 是最低 macOS 11 的 Universal 包，供 macOS 15–26 使用。0.29.0 要求 macOS 27，只有 arm64。

## 历史与实测

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名和 Gatekeeper 公证检查。`channel-verify` 通过 Sparkle 将 0.15.15（2400）识别为可升级至 0.29.0（7008），并判断新包已是最新。

两条系统分支分别使用 [旧系统日志](https://itsycal.s3.amazonaws.com/releasenotes-macos11.html)和[新系统日志](https://itsycal.s3.amazonaws.com/releasenotes.html)。跟随 Sparkle 选中的页面，按日期注释和版本标题归组。

[0.13.1（2150）](https://itsycal.s3.amazonaws.com/Itsycal-0.13.1.zip) 使用早期 [Apple Silicon feed](https://s3.amazonaws.com/itsycal/itsycal-apple-silicon.xml)，无 EdDSA 公钥。该源只返回 [0.15.5（2302）](https://d1w6hgnrqxn8i.cloudfront.net/Itsycal-0.15.5.zip)，日志却指向新版的 macOS 27 页面。0.15.5 实包已改用上述按系统分流的 feed。两个包均通过公证与严格签名检查，Team 相同。仅将这个 Bundle ID 声明的旧地址精确替换成现行地址。

## 一键安装

在虚拟机中对 0.15.15 执行 `duo install com.mowglii.ItsycalApp --yes`，成功原位升级。更新时核验了 Sparkle 归档签名。升级后通过严格代码签名检查，Team 不变，重新检测已是最新。

0.13.1 也成功原位升级至 0.29.0，日志和目标版本一致。此路径没有旧公钥，升级时使用代码签名及 Team 校验。复检已是最新。

## 夜扫覆盖

`sparkle:com.mowglii.ItsycalApp:stable` 登记新版实包声明的正式版 feed 与 EdDSA 公钥。

`duo verify-install --full --only com.mowglii.ItsycalApp` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only com.mowglii.ItsycalApp` 通过，`changelog:com.mowglii.ItsycalApp:-` 解析到 3 个版本。

`duo verify --only com.mowglii.ItsycalApp` 的 `feed:com.mowglii.itsycalapp` 验证了旧地址替换和下载可达性。`sparkle:com.mowglii.ItsycalApp:stable:legacy-no-key` 通过完整安装包身份检查，无旧公钥可用于归档签名连续性验证。
