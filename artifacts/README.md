# 构建产物

源码检出后，这个目录只有产物索引。镜像和安装包可以在本机生成，不随 Git 源码跟踪。

| 当前文件 | 内容 |
| --- | --- |
| `DualKey-Voice-2.09.zip` | Mac App 1.19 和 C147 固件 2.09，支持逐键设置自定义快捷键 |
| `m5stack-dualkey-voice-2.09/` | C147 固件镜像、调试文件和 `SHA256SUMS` |
| `DualKey-Voice-Mac-1.18.zip` | 单独更新 Mac App：通过 DualKey USB 打字，保留标点计数及 Apple 中文补标点选项 |
| `DualKey-Voice-Mac-1.16.zip` | 单独更新 Mac App；录音键提交默认开启 |
| `DualKey-Voice-Mac-1.15.zip` | 只更新 Mac App 的自动标点；继续使用 2.08 固件 |
| `DualKey-Voice-2.08.zip` | Mac App 1.14、C147 固件 2.08、固件校验清单及独立安装说明 |
| `DualKey-Voice-2.07.zip` | 回退基线：Mac App 1.13 + C147 固件 2.07 |
| `m5stack-dualkey-voice-2.08/`、`m5stack-dualkey-voice-2.07/` | 合版固件镜像、调试文件和 `SHA256SUMS` |
| `m5stack-dualkey/`、`m5stack-dualkey-ble-probe/` | 各自独立的诊断固件 |
| `github/` | 用 `python3 scripts/export-source.py` 生成的源码目录和 ZIP |

编译和打包命令见[项目首页](../README.md)，安装包格式见[安装说明](../docs/install-release.md)。旧版包和诊断产物可能仍保留在原工作目录，用于回退；从源码检出无法直接取得这些旧镜像。私有设备备份放在根目录的 `backups/`，不会进入源码包。
