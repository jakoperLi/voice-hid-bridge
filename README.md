# DualKey Voice

在 Mac 上听写，通过蓝牙把文字发给 M5Stack Chain DualKey（C147），再由 DualKey 以标准 USB 键盘向目标电脑打字。公司瘦客户端和 CentOS 无需安装软件或接入 Mac 的网络。

当前构建是 **Mac App 1.24 + C147 固件 2.10**，支持 OpenAI 分句听写和逐键设置自定义快捷键。识别默认开启自动标点，USB 打字速度默认选「自动」。中文快档通过 Docker 的 GTK 和 VTE 回放。详见[兼容性与验收](docs/compatibility.md)。

![DualKey Voice：每个拨档各自设置键位和颜色](docs/images/dualkey-bindings-1.11.png)

| 要做什么 | 入口 |
| --- | --- |
| 装 App、查看两键手势、配置灯光或回退固件 | [使用与烧录](docs/dualkey-voice.md) |
| 构建或打包 App 和固件 | [构建产物索引](artifacts/README.md) · [安装包说明](docs/install-release.md) |
| 在本机先验证 Linux 输入 | [Docker 测试台](lab/docker/README.md) |
| 维护源码、查看通信设计 | [架构](docs/architecture.md) · [BLE 协议](docs/dualkey-voice-protocol.md) · [更新记录](CHANGELOG.md) |
| 准备提交到 GitHub | [发布步骤](docs/publishing.md) · [第三方声明](THIRD_PARTY_NOTICES.md) |

## 快速试用

1. 在 Mac 打开 DualKey Voice。把 DualKey 的 USB 插到**接收键盘输入的电脑**：在本机浏览器里测试 Docker 时插 Mac；测试 ETX 时插获准使用的瘦客户端。已有配对可直接居中使用；首次配对见[使用说明](docs/dualkey-voice.md)。
2. 将目标的空白编辑器放在前台并点击编辑区。先用英文确认收字；要输入中文，先用普通键盘试 `Ctrl+Shift+U` → 松开 → `4e2d` → 空格，预期得到「中」。通过后，在 App「通用 → USB 打字」选「中英混合」，保留自动速度。目标漏字或出现裸码时，改用 5 ms（保留中文等待）或 20 ms（兼容）。
3. 在「设备 → 听写输出」选「直接打字」。初次测试时如只想核对文字，可先取消「允许用录音键发回车」。默认中档按住靠挂绳孔的 Key2，等录音灯亮后说话，松手等待输出；测试期间别切回 App。远离挂绳孔的 Key1 默认短按退格、长按连删。

如果 App 显示「已完成 USB 输出」但目标没字，先检查浏览器是否在前台、光标是否仍在编辑区。若只收到 `4e2d` 等裸码，说明目标这次未完成 Unicode 输入，改回 ASCII 后再排查。USB 成功回执无法证明目标应用收到了文字。

## 从源码维护

在 Mac 的工程根目录运行：

```sh
bash scripts/build-voice-mac.sh            # 默认生成版本化的 .app
bash scripts/setup.sh                      # 首次准备固件工具链时运行
bash scripts/build-dualkey-voice.sh        # 生成 C147 合版固件与 SHA256SUMS
bash scripts/test-dualkey-voice.sh        # 合版控制器和 Mac 协议测试
bash scripts/package-dualkey-voice.sh     # 校验版本、签名和固件后打包
```

App 需要 Apple Silicon、macOS 14 或更新版本；从源码编译需要 Xcode 或 Apple Command Line Tools，以及 Python 3 来运行测试和固件工具脚本。Whisper 另需在 Mac 安装 `whisper-cli` 和多语言模型。固件编译使用 Arduino CLI 1.3.1、Arduino-ESP32 3.3.2、Adafruit NeoPixel 1.15.2，首次安装会下载到 `.tools/`。

加上 `DUALKEY_DOCKER=1` 可把合版测试扩展到 GTK、VTE 和关闭系统自动重复后的连删回放；准备镜像见 [Docker 说明](lab/docker/README.md)。验证构建如需保留已发布的固件镜像，可为构建脚本传入 `DUALKEY_ARTIFACTS_DIR` 指向单独目录。编译、测试和打包都不会烧录设备。

| 目录 | 内容 |
| --- | --- |
| `mac-app/dualkey-voice/` | 当前 macOS 菜单栏 App：录音、识别、连接、键位和灯光 |
| `esp32-firmware/m5stack-dualkey-voice/` | 当前 C147 合版固件：BLE、实体键、配色和 USB HID |
| `esp32-firmware/common/` | 主线和独立验证固件共用的 HID 编码、按键排程 |
| `lab/docker/`、`tests/`、`scripts/` | Linux 测试台、自动回归和编译／打包／烧录工具 |
| `docs/`、`artifacts/` | 使用、验收和维护文档；版本包、镜像和校验值 |
| `build/`、`.tools/`、`backups/` | 本机编译产物、工具缓存和设备备份 |

[ESP-KeyBoard S3](docs/esp-keyboard-integration.md) 支持在 USB 模式下从 Mac 接收 BLE 文字。默认关闭，独立构建，完整工程已编译并烧录，端到端输入待实测。

早期诊断工程仍可独立使用：[C147 USB 固定文本测试](docs/flashing.md)、[BLE 收发探针](docs/ble-probe.md)。这些目标与 C147 合版固件分开构建和烧录。

项目暂未指定项目级许可证。[第三方声明](THIRD_PARTY_NOTICES.md)记录了随源码提供的上游文件和录音样本。
