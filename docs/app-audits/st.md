# FinalShell

## 覆盖矩阵

官网 Apple Silicon PKG 内的 `FinalShell.app` 使用 Bundle ID `st` 和原始 Bundle Name `FinalShell`。Duo 同时匹配二者。官网固定下载地址支持 HTTP Range。检测只读 XAR 目录及 `PackageInfo` 中匹配该 app 的版本。更新按钮打开官网。 [官网下载页](https://www.hostbuf.com/t/988.html)

## 夜扫覆盖

`vendor:st:stable` 检查远端安装包元数据，`changelog:st:-` 检查官网历史说明。未注册一键安装或安装包字节夜扫。 [更新日志](https://www.hostbuf.com/t/989.html)

## 历史与实测

2026-12-08，官网页面标 4.6.3、最新日志标 4.6，官方 PKG 的 `PackageInfo` 及 payload 均报 4.6.5。读取 XAR header 返回 HTTP 206。VM 上 `pkgutil` 报 PKG 未签名，Gatekeeper 安装评估报 `no usable signature`。内层 app 的签名没有 Team ID。
