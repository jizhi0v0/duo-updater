# 讯飞输入法

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对官网通用版。Bundle ID `com.iflytek.inputmethod.iFlytekIME`，Team `QM72BQYUL3`，最低系统 12.0。短版本 1.1.1012，构建号 1012。

## 更新检测与覆盖

[官网](https://srf.xunfei.cn/) 的下载组件读取[官方清单](https://imeclient.openspeech.cn/open-platform/official-downloads)。按官网定义选择操作系统 macos、发行版 default、架构 default、渠道 default 且可用的记录。仅比较短版本。官网旧 /mac 链接仍指向 1.1.1008，实测 403，不采用这个链接。未确认另有 Mac 测试轨道或旧 Bundle ID，未验证旧版。

## 一键安装

只检测公开 GA。ZIP 内是交互安装器 iFlytekIMEInstaller，实际输入法位于其 Contents/Resources 下。清单未提供交接所需的 SHA-256。不直接复制内层应用，也不在共享 VM 修改输入源。未执行安装、升级与重启。清单未见差分包，客户端差分能力和已停放缓存未验证。

## Changelog

公开清单只有发布版本和下载信息。未核实 Mac 版本对应的公开日志。

## 夜扫覆盖

`duo verify --vendor --only com.iflytek.inputmethod.iFlytekIME` 检查 `vendor:com.iflytek.inputmethod.iFlytekIME:stable`。没有安装路线，不做安装包夜扫。

VM 的版本夜扫通过。工具识别到 ZIP 地址并提示可评估安装，已核对上述限制。

## 真包验证

解压 ZIP 并核对签名。对内层 iFlytekIME.app 运行 channel-verify，识别 stable，Vendor 判定 1.1.1012 为最新，无日志。
