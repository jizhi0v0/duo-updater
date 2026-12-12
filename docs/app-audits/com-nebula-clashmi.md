# Clash Mi

## 更新检测与渠道

[上游发行记录](https://github.com/KaringX/clashmi/releases) 使用四段版本。直装版的短版本只有前三段，构建号给出第四段。正式渠道跟进正式发行，预览渠道可升级至更新的预览或转入正式版。两个渠道使用同一 ID `com.nebula.clashmi`。商店与 TestFlight 不拼接版本，保留原有管理路径。

### 自动更新渠道

上游通过[应用组](https://github.com/KaringX/clashmi/blob/v1.0.34.2003/lib/app/utils/app_utils.dart#L38-L40)和[配置文件路径](https://github.com/KaringX/clashmi/blob/v1.0.34.2003/lib/app/utils/path_utils.dart#L305-L308)定位 `~/Library/Group Containers/group.com.nebula.clashmi/setting.json`。[设置管理器](https://github.com/KaringX/clashmi/blob/v1.0.34.2003/lib/app/modules/setting_manager.dart#L277-L322)把 Auto Update Channel 写入顶层 `auto_update_channel`。[更新器](https://github.com/KaringX/clashmi/blob/v1.0.34.2003/lib/app/modules/auto_update_manager.dart#L363-L398)按该设置筛选发布。

- 获得完全磁盘访问权限后，直装版优先跟随 `stable` 或 `beta`，所以预览版可以退出预览，正式版也可以订阅预览。其他非空渠道名按上游回退至正式版。配置目录同时保存缓存，渠道变更在重新扫描时生效。
- 文件不存在或没有保存渠道时，按完整版本查询对应的 v 开头标签，由 prerelease 判轨。配置损坏、读取失败或超时时，暂停对该副本的更新建议。
- 未授权时不访问该应用组，只检查正式版。已安装的预览版若高于当前正式版，不会收到降级建议。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 验证 [1.0.33.1905](https://github.com/KaringX/clashmi/releases/tag/v1.0.33.1905)、[1.0.34.2002](https://github.com/KaringX/clashmi/releases/tag/v1.0.34.2002) 和 [1.0.34.2003](https://github.com/KaringX/clashmi/releases/tag/v1.0.34.2003) 三份 universal DMG。Team 为 `TNPM9PFX3W`，SHA-256 与 GitHub 一致，严格验签和 Gatekeeper 通过。原先均无来源。接入后 VM 检测旧正式版 1905 和预览版 2002 均可升至正式版 2003，新包显示最新。

同一虚拟机确认该应用组及 `setting.json`（1438 字节）存在，读取内容时权限被拒绝，未额外授权。授权后按偏好切换渠道的分支使用隔离配置文件单测覆盖，未在虚拟机中读取实际偏好。

## Changelog

按 GitHub 发布的正式与预览状态解析，预览历史包含转正版本。VM 实测正式历史 9 版，预览历史 20 版，当前版 2 条。

## 一键安装与夜扫

使用上游完整的 macOS universal DMG，未选同版 PKG，未发现差分。版本检查为 `github:KaringX/clashmi:stable` 和 `github:KaringX/clashmi:beta`，日志为 `changelog:com.nebula.clashmi:stable` 和 `changelog:com.nebula.clashmi:beta`。整包夜扫 `install:github:KaringX/clashmi:stable` 和 `install:github:KaringX/clashmi:beta` 均通过，当前均为 1.0.34.2003。

签名 Release CLI 实测 1905 在关闭和运行时均成功升级至 2003，重启后复检为最新。另将关闭的预览版 2002 升至 2003。三个副本均验证了备份、Team、严格验签与公证。
