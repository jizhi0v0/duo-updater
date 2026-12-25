# 百度输入法

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对官网通用版。系统输入法进程来自 `BaiduIM.app`，Bundle ID `com.baidu.inputmethod.BaiduIM`，Team `738UU3Y57V`，最低系统 10.9。外层安装器和卸载器不属于本规则。

## 更新检测与覆盖

[官网 Mac 下载入口](https://srf.baidu.com/?c=j&e=d&platform=mac) 以 302 指向 imeres.baidu.com 或 imeresvrf.baidu.com 的 Mac DMG。仅从文件名提取构建号，跳转中的临时 auth_key 不参与比较。文件名给出 6.0.3.66，末尾 1000e 不计入版本。输入法短版本为 6.0，构建号为 6.0.3.66，按构建号比较。未确认独立测试渠道或旧 Bundle ID，旧版构建号格式没有实包验证。

## 一键安装

只检测官网公开 GA。DMG 同时带安装与卸载工具，真正的输入法位于安装器 Contents/Resources 下。需要通过厂商交互安装器部署到输入法目录。官网跳转不提供交接验证需要的 SHA-256。未直接替换嵌套应用或修改 VM 输入源，未执行安装、升级与重启。官网未给出增量包，后台差分能力和缓存停放未验证。

## Changelog

跳转未提供说明。未核实与四段构建号对应的公开日志。

## 夜扫覆盖

`duo verify --vendor --only com.baidu.inputmethod.BaiduIM` 检查 `vendor:com.baidu.inputmethod.BaiduIM:stable`。未声明安装路线，不做安装包夜扫。

VM 的版本夜扫通过。工具识别到 DMG 地址并提示可评估安装，已核对上述限制。

## 真包验证

只读挂载并核对签名。对内层输入法运行 channel-verify，识别 stable，Vendor 按 6.0.3.66 判定为最新，无日志。
