# 工作原理

```mermaid
flowchart LR
    A[Mac 麦克风] --> B[语音识别和预览]
    B -->|确认发送或启用实体键直接打字| C[Mac BLE Central]
    C <-->|BLE GATT：文字、按键与状态| D[DualKey C147]
    D -->|USB HID 键盘报告| E[瘦客户端与浏览器]
    E --> F[ETX / Linux 目标应用]
```

Mac 只需接入 DualKey 的 BLE，不连接瘦客户端所在的网络。公司客户端和服务器无需安装本项目的软件。DualKey 同时运行自定义 GATT 服务和原生 USB 键盘，BLE 不提供蓝牙键盘输出。App 的 Apple 联网识别测试须主动启用，只更新预览；日常默认路径使用本机识别。

## 识别、传输与输出

- `mac-app/dualkey-voice/`：SwiftUI 菜单栏、麦克风录音和转写、预览改稿、CoreBluetooth 会话和配置。`BrandMark.swift` 生成菜单栏图案，Finder 图标作为 `Resources/DualKeyVoice.icns` 随源码提供。App 负责选择输入策略并检查文本，字节分包后送到板上。
- `esp32-firmware/m5stack-dualkey-voice/`：接收分包，核对序号、长度、CRC 和任务，完整预编码，再逐个排程 USB 报告；同一控制器负责手势、灯态和设置保存。
- `esp32-firmware/common/`：主线和诊断固件共用的 US 键盘编码及 HID 报告排程。默认用 ASCII；新版 App 的速度默认自动选档，2.08 使用 5 ms 按键节奏和缩短的 Unicode 等待，旧固件使用原 5 ms 档。已验证兼容的目标可启用中英混合，ASCII 直发，非 ASCII 逐个走 GTK Unicode 输入。`Ctrl+Shift+U` 只用于单字符编码，不在开录时开启常驻模式。

[BLE 协议](dualkey-voice-protocol.md)区分接收完成和 USB 报告完成。USB 完成只是板端回执；浏览器焦点、输入法、布局和 ETX 转发都可能影响实际文字。断线时停止队列，重连先释放按键并丢弃旧任务，不补发文字或回车。已到达目标的键无法撤销。重启前后也无法仅凭 USB 回执判断目标已输入多少。

App 默认允许录音键手势提交，也可手动关闭。识别文字不能构造回车；只有通过授权并明确做出提交手势，才允许发送一次 Enter。普通停录可连续输入多段；失败、中止、断线或没有可提交文字时不发回车。详见[使用说明](dualkey-voice.md)。

## 键位与灯光

左档默认 Key2 短按切换录音方式、长按至少两秒松手进入配对，Key1 保留。中档默认 Key2 录音、Key1 退格。右档默认未分配。App 可配置三个档位各自的键位动作和待机色，也可分开设置两颗灯的状态配色。左档双键长按是保留的配对入口。

录音或发送中拨档，等本段结束且按键松开后再应用新档位。正常 USB 供电时，拨动本身不发按键、不发录音指令。配对、录音和故障提示可临时覆盖配置的待机色。实物引脚与拨档依据见[硬件](hardware.md)。

## 独立诊断固件

[C147 固定文本探针](flashing.md)用于隔离 USB、布局和输入法问题；[BLE 探针](ble-probe.md)只核对接收的字节和 CRC。全尺寸 [ESP-KeyBoard S3 参考扩展](esp-keyboard-integration.md)在 USB 模式可启用 NimBLE 文字服务，复用手动任务和 USB 调度，保留原厂 BLE 键盘模式。整机尚未验证。
