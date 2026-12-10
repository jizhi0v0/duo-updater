# CodeGraff CLI

[CodeGraff](https://github.com/justrach/codegraff) 的命令是 `graff`。Duo 扫描官方脚本默认目录、`HARNESS_DIR` 和用户 PATH 中的独立 Apple Silicon 二进制。只读取 Mach-O 中的版本标记。Stable 与带 `-beta.` 的 Beta 各自读同轨 GitHub 发布和结构化说明。更新需匹配官方归档中的旧二进制字节，再按 GitHub 发布摘要校验目标归档并原位替换单个可执行文件。只读路径、改签或构建出来的副本由来源侧管理。桌面 CodeGraff 管理的 `~/.harness/bin/graff` 由桌面产品更新。若已装厂商的 `nanocua.app`，界面提示使用 CodeGraff 升级两者。

## 夜扫覆盖

App 夜扫以 bundle 及签名身份为单位。CLI 版本、发布说明、校验和替换由 provider 测试和 VM 验证覆盖。

## 历史与实测

2026-12-10 检查 0.302.74.98、0.302.74.99 和 0.302.74.100-beta.267.1 的 arm64 归档。Stable 实包有 Developer ID，所检 Beta 包采用 ad-hoc。发布归档还可能包含可选的助手 App，不属于独立 CLI 的替换范围。

Apple Silicon macOS 27.2 VM 验证 Stable 0.302.74.98 → 0.302.74.99、Beta 0.302.74.90-beta.265.1 → 0.302.74.100-beta.267.1。
