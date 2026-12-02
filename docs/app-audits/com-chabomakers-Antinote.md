# Antinote

## 历史与实测

2026-12-02 核对官网 DMG 的 Info.plist。稳定版 2.1.3 和测试版 2.1.4b10 的标识均为 `com.chabomakers.Antinote`，两份包的 SUFeedURL 均指向稳定版。稳定版和测试版的 appcast 各自提供完整历史，已发布版本会进入测试版历史。稳定版以 CDATA 包住 HTML，测试版以 XML 实体转义 HTML。每个条目的正文包含多个版本，实际版本来自正文标题。[稳定版 feed](https://antinote.io/updates/appcast.xml) · [测试版 feed](https://antinote.io/updates/beta/appcast.xml)

同日 Setapp 目录的 `com.chabomakers.Antinote-setapp` 为 2.1.2，该版本的说明收录在稳定版历史中。常规版本检测及安装路径沿用原实现。本次新增的两个更新日志配方均由 nightly changelog verify 枚举。[Setapp 目录](https://store.setapp.com/store/api/v8/en)
