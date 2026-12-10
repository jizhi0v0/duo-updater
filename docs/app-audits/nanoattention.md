# nanoattention

项目 [nanoattention](https://github.com/justrach/nanoattention) 的主命令是 `nano`，由用户解包到自选目录。Duo 在常用用户 bin 和 PATH 中识别独立 macOS arm64 可执行文件，只读 Mach-O 中的版本标记。GitHub 发布说明结构化显示。只有包含 `nano-aarch64-macos.tar.gz` 的稳定标签参与版本选择。更新校验 GitHub 发布摘要及旧二进制与对应官方归档中的字节一致性后原位替换。

同仓库的 Flint 和 iOS/XCFramework 资产各有独立用途。Flint macOS 样本没有 Nano 使用的版本标记，Duo 将其留给独立分发流程。

## 夜扫覆盖

App 夜扫以 bundle 及签名身份为单位。CLI 版本、发布说明、校验和替换由 provider 测试和 VM 验证覆盖。

## 历史与实测

2026-12-10 检查 0.3.81 和 0.3.82 的 Nano 归档，二进制为 ad-hoc 签名。0.3.83 标签在首次检查时尚未附上 Nano 资产。

官方 0.3.0 归档内的二进制自报 0.2.0，且与 0.2.0 归档中的字节不同。该样本可以检测当前版，字节校验会保留手动更新路径。

Apple Silicon macOS 27.2 VM 从官方 0.3.81 原地更新到 0.3.82。
