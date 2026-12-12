# 天翼云盘

2026-12-12 在 Apple Silicon macOS 27.2 VM 核对官网签名 Mac 版。Bundle ID `21cn.cloud.dist`，Team `Z429JQWA8Q`。1.1.0 的短版本与构建号相同，最低系统 10.10。

## 更新检测与覆盖

[下载中心](https://cloud.189.cn/web/static/download-client/index.html) 的[公开客户端清单](https://cloud.189.cn/api/portal/listClients.action)包含多平台条目。仅取 TELEMAC 的 clientVersion，跳过版本更高的 Windows。未见 Mac 分支标记或旧 Bundle ID。仅核验当前包，没有旧版样本。

## Changelog

读取同一条目的 upgradeTip。缺少说明时不跨条目取下一平台的内容。

## 一键安装

仅检测，入口指向官网下载页。公开 GA 的 DMG 为 78,343,550 字节，签名及公证通过，主程序仅 x86_64。官方未列 Apple Silicon 包，运行依赖 Rosetta。清单链接包含临时签名，未提供强摘要。未验证旧版到该 Intel 包的兼容性，不自动替换。未在 VM 安装、启动或执行升级。清单未见增量包，客户端差分和缓存停放未验证。

## 夜扫覆盖

`duo verify --vendor --changelog --only 21cn.cloud.dist` 检查正式版探测和说明。没有安装路线，安装夜扫不枚举该包。

VM 的版本与日志夜扫均通过。channel-verify 对挂载包返回最新，日志中 1.1.0 显示一条家庭共享及拖拽上传的说明。
