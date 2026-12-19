# 维护交接

当前源码为 **Mac App 1.23 + C147 固件 2.09**，支持自定义快捷键。下面的实物记录来自固件 2.08 及更早版本。每次整理源码时，可以复跑本页的检查，再按[发布指引](publishing.md)导出一份干净目录。

| 检查 | 结果与范围 |
| --- | --- |
| Mac App 编译与签名 | Apple Silicon 版本构建通过；使用本机 ad-hoc 签名，没有 Developer ID 或公证。 |
| C147 交叉编译 | 合版、独立 USB 固定文本版和 BLE 收发探针均可编译。 |
| C147 实物 | 2.08 应用区写入后正常枚举为标准 USB 键盘，Mac App 沿用原配对并收到中文快档支持回执。2.07 的完整写入记录及各场景验证范围见[兼容性与验收](compatibility.md)。 |
| Docker Linux | GTK 和 VTE 的中英混合报告回放通过；禁用系统自动重复后，GTK 的固件连删回放也通过。实物链路曾在 noVNC 中打出中英混合文字；目标失去焦点会导致看不到输入。 |
| 识别 | Whisper 已验证可用麦克风录音；Apple 允许联网模式曾精确转写内置真人样本，处理位置未能确认。App 1.13 的静音与低电平提示通过 WAV 文件测试。识别率受口音、麦克风、模型和内容影响，未作量化验收。 |
| ESP-KeyBoard S3 | 离线准备、仲裁回归和扩展目标文件交叉检查通过；已完成 ESP-IDF 5.3.4 整机链接和实物烧录校验，语音输入待验证。 |

优先补测两项：使用实体 Key1 在目标编辑器长按退格、松手确认停止；在真实 ETX 上分别测试普通键盘的 Unicode 输入和 DualKey 的混合文本，终端、图形编辑器和 Claude Code 分开记录。不要用 Docker 结果替代真实环境的验收。

重跑时用独立输出目录，避免覆盖写入设备的参考镜像和校验值：

```sh
bash scripts/build-voice-mac.sh
bash scripts/test-dualkey-voice.sh
bash scripts/test.sh
bash scripts/test-ble-probe.sh
python3 scripts/prepare_esp_keyboard.py --offline
DUALKEY_ARTIFACTS_DIR="$PWD/build/firmware-check" bash scripts/build-dualkey-voice.sh
```

实物备份和历史镜像只保存在原本机工作目录；不要把原板 Flash、串口实测路径和用户录音打进源码包。版本记录见[更新日志](../CHANGELOG.md)。
