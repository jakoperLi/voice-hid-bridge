# Mac 构建、备份与烧录

**本文适用于 M5Stack Chain DualKey / C147 阶段一固件。** 烧录前确认实物确实是 C147，并先读取芯片信息和备份整片 Flash。

所有命令在 Mac 的项目根目录运行。使用 USB 数据线，侧边开关拨到中间。进入下载模式时，先拔线，按住远离挂绳孔的 Key1，重新插线后松开。 [硬件确认与引脚](hardware.md)

## 构建

```sh
bash scripts/test.sh
bash scripts/setup.sh         # 首次安装工具链时运行
bash scripts/build-dualkey.sh
```

脚本使用通用 ESP32S3 Dev Module 配置和明确的 C147 引脚，不依赖 M5Unified 或 M5 专属板包。固定参数：8MB Flash、无 PSRAM、USB-OTG/TinyUSB、CDC/MSC/DFU on boot 全关闭。此处 `USBMode=default` 在固定版本中表示 USB-OTG；不是 Hardware CDC/JTAG。编译期同时检查芯片、USB 模式和自动接口开关。

Mac 需要可用的 Python 3 和 Xcode Command Line Tools（Clang、make）。在未安装 Rosetta 的 M3 上，脚本会从校验过的 Arduino ctags 5.8-arduino11 固定源码构建原生 ARM64 工具，处理旧源码与新 macOS SDK 的属性宏重名；只替换项目本地的 ctags，保留 Intel 原件，不安装 Rosetta。

可用 Arduino IDE 打开 `esp32-firmware/m5stack-dualkey/m5stack-dualkey.ino`。保留原有目录结构，以便引用共用的编码和排程头文件。项目验证使用 CLI。

首次 SDK 安装下载约 GB 级数据。安装脚本先从官方包索引按小分段缓存并校验 SHA-256，再调用官方安装器。若下载超时，保留缓存，网络恢复后重跑 `setup.sh`。断点缓存位于 `.tools/range-parts/`。

GitHub 下载慢时，可以使用乐鑫官方中国区镜像，仍按原始索引校验完整包：

```sh
VHB_USE_CHINA_MIRROR=1 bash scripts/setup.sh
```

## 识别设备与备份

先确认实物是 C147，再按 `hardware.md` 进入 ROM 下载模式。可以在 Mac 上查看串口：

```sh
ls /dev/cu.*
```

记录实际出现的 `/dev/cu.usbmodem...`，不要选择蓝牙串口。官方工具位于项目 `.tools/arduino/packages/esp32/tools/esptool_py/5.1.0/`；以下 Python 调用会找到官方安装的 `esptool` 可执行文件并原样传参。

```sh
python3 scripts/esptool.py --chip esp32s3 --port /dev/cu.usbmodemACTUAL --before no-reset --after no-reset chip-id
python3 scripts/esptool.py --chip esp32s3 --port /dev/cu.usbmodemACTUAL --before no-reset --after no-reset flash-id
```

将 `ACTUAL` 替换成实测串口。芯片/容量不符时停止。刷入会替换原有固件；建议先保存整片 8MB Flash 到 Mac：

```sh
mkdir -p backups
python3 scripts/esptool.py --chip esp32s3 --port /dev/cu.usbmodemACTUAL --before no-reset --after no-reset read-flash 0x0 0x800000 backups/c147-before-phase1.bin
shasum -a 256 backups/c147-before-phase1.bin
```

如果读取报加密、安全启动或权限错误，先核实恢复途径；不要尝试改 eFuse 或解除保护。不要对不同设备回写备份。

## 烧录

```sh
bash scripts/upload-dualkey.sh /dev/cu.usbmodemACTUAL
```

重启退出 ROM 下载模式。正常固件只注册一个标准键盘 HID，无串口、鼠标或磁盘；需在 Mac 的系统信息中观察 USB 枚举。ESP32-S3 ROM 下载模式出现的串口不等同于运行固件的接口。

若校验通过后仍显示下载串口，拔线再插回，重新插入时松开两个键。

先在 Mac 空白文本框验证测试 1 的英文和中止键。macOS 本地不支持这个 Linux Unicode 快捷键，**不要用 Mac 上的中文失败判断 CentOS 不兼容**。

运行新固件时，Mac 应显示 `DualKey C147 HID Probe`。设备枚举后，先切到 ABC／英文，在空白文档短按并松开 Key2，检查是否得到 `Hello World 123`，包括两个空格。若 Mac 识别了键盘，但按钮没有响应，可先按 [M5Stack 的重启方法](https://docs.m5stack.com/en/chain/Chain_DualKey)：把拨动开关拨到中间，拔掉 USB，松开两键再插回。等设备重新识别后，在空白文档里只短按一次 Key2；Key1 会切换测试内容。

## 恢复

在 ROM 下载模式，将同一设备的备份恢复：

```sh
python3 scripts/esptool.py --chip esp32s3 --port /dev/cu.usbmodemACTUAL write-flash 0x0 backups/c147-before-phase1.bin
```

或按官方出厂固件文档使用 M5Burner 恢复 **C147** 对应镜像。恢复后断电并正常重启。

`artifacts/m5stack-dualkey/m5stack-dualkey.ino.bin` 是从 `0x10000` 加载的应用镜像。`upload-dualkey.sh` 校验镜像并让 Arduino CLI 按各镜像的正确地址烧录。8 MB 合并镜像只用于需要完整镜像的工具，日常测试使用上述脚本。
