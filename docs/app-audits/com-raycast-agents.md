# Raycast Agents

## 覆盖矩阵

独立 macOS 客户端，按 `com.raycast.agents` 匹配。官网 [Agents](https://www.raycast.com/agents)
提供 Apple Silicon DMG。实测 0.11 与 0.12 均要求 macOS 26，按营销版本比较，排除
旧系统、Intel 和独立的 Raycast 启动器。未验证更早的内测包、其他签名或私有通道。

## 更新与日志

在 agents.raycast-releases.com 上均使用 platform=macos&architecture=arm64。
查询 /releases/latest 时省略 version，传当前版本会收到 204。安装使用 /download/web
即时获取签名重定向，避免保存十分钟后失效的地址。走标准 DMG 验签及同团队校验，
不依赖 MD5 授权安装。未接入增量或自更新暂存包。

/releases 的 releases 数组提供 version、created_at 和 Markdown changelog。
按源顺序展示有内容的版本。官网通用日志属于启动器。夜扫覆盖 vendor 与 changelog。

## 历史与实测

2026-12-18，macOS 27.2 arm64 VM。duo verify --only com.raycast.agents 两项通过。
使用历史接口中的 0.11.0.0，duo install 备份、下载、验签并替换到 0.12.0.0。
复查无待更新，Gatekeeper 接受，更新后的应用可以启动。未登录。
