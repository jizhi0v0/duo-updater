# Deskflow

`org.deskflow.deskflow` 的独立版使用 [GitHub 正式发布](https://github.com/deskflow/deskflow/releases)。只读三段数字的 v 标签，排除 continuous。以 v1.27.0 为例，应用两个版本字段均为 1.27.0.0，选用同标签下唯一的 deskflow-1.27.0-macos-arm64.dmg。保留非零修订号的大小关系。仅支持完整 DMG。

## 历史与实测

2026-12-25，Apple Silicon macOS 27.2 VM。官方 1.26.0.0 临时签名且封装无效，检出 1.27.0.0 后因本地无 Team ID 拒绝覆盖。1.27.0.0 的 GitHub SHA-256 和整包验签通过，团队 5QCJCX8C37。仍须遵守安装时的团队匹配。未验证同团队旧版到新版的实际替换。
