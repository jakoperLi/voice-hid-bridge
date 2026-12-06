# 第三方来源与许可

项目自身代码暂未指定项目级许可证。以下第三方材料的版权、许可和声明继续适用于各自文件。

| 包内材料 | 来源与声明 |
| --- | --- |
| `tests/fixtures/apple-speech-sample.wav`；也打包入 App | [AISHELL-3](https://www.openslr.org/93/) 的真人普通话样本，Apache License 2.0。副本由 44.1 kHz 转为 16 kHz 单声道 PCM。作者、原录音链接、转录和许可全文见 [aishell3-notice.txt](tests/fixtures/aishell3-notice.txt)，App 也包含该说明。 |
| `esp32-firmware/esp-keyboard-upstream/` | Espressif [esp-iot-solution](https://github.com/espressif/esp-iot-solution) 的固定提交 `4962410c80a51cd5822da1d8d2041eb4285265f1`。快照保留[上游 Apache 2.0 许可证](esp32-firmware/esp-keyboard-upstream/LICENSE)、组件的许可证和文件中的原始声明。具体组件依各文件及上游说明。 |
| `tests/upstream/hid_report_types.h` | 从同一 Espressif 快照取出的测试头文件。文件保留 Espressif 版权及 `Apache-2.0` 标识，许可全文见上述上游文件。 |

Arduino CLI、Arduino-ESP32、Adafruit NeoPixel、Whisper 可执行文件／模型及 Docker 底层镜像均须另行安装或构建。源码包不包含这些工具链或模型。公开分发固件镜像前，须单独核对镜像中链接或随附的第三方组件及相应义务；[Arduino-ESP32 3.3.2](https://github.com/espressif/arduino-esp32/blob/3.3.2/LICENSE.md) 与 [Adafruit NeoPixel 1.15.2](https://github.com/adafruit/Adafruit_NeoPixel/blob/1.15.2/COPYING) 的上游许可是核对起点。
