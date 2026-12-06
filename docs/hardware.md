# 硬件确认与引脚

独立固件针对 **M5Stack Chain DualKey / C147**，使用 ESP32-S3 的原生 USB-OTG、两个实体按键和两颗 RGB LED。已在一块 DualKey 上核对 ESP32-S3 与 8 MB Flash，并测试正常 USB 键盘枚举；板卡修订仍须以实物为准。

## 官方资料

- M5Stack [Chain DualKey 产品与 PinMap](https://docs.m5stack.com/en/chain/Chain_DualKey)：ESP32-S3FN8，8MB Flash，USB-C，原生 USB-OTG。
- M5Stack [USB HID 示例与下载模式](https://docs.m5stack.com/en/arduino/chain_dualkey/hid)：官方示例使用 Arduino-ESP32 USB HID。
- M5Stack [按键定义](https://docs.m5stack.com/en/arduino/chain_dualkey/button)：Key1 远离挂绳孔，Key2 靠近挂绳孔。
- [官方出厂固件仓库](https://github.com/m5stack/M5DualKey-UserDemo)。

核对日期：2026-10-24。

| 项目 | C147 定义 | 阶段一固件处理 |
| --- | --- | --- |
| Key1 | GPIO0，低电平按下 | 输入，上拉；也是启动绑带脚 |
| Key2 | GPIO17，低电平按下 | 输入，上拉 |
| 2×WS2812 数据 | GPIO21 | 两颗 GRB LED |
| WS2812 电源使能 | GPIO40 | 输出高电平 |
| USB D− / D+ | GPIO19 / GPIO20 | 交由原生 USB 外设管理 |
| 侧边开关检测 | GPIO8 / GPIO7 | 不配置；尤其不能输出高电平 |
| 电池 / VBUS / 充电检测 | GPIO10 / GPIO2 / GPIO9 | 本阶段不使用 |

不连接 HY2.0 扩展口，不控制电源开关逻辑。第一阶段仅使用 USB 供电；不评估电池续航或休眠。

GPIO19/20 接原生 USB 是关键：只有供电的线缆、UART 转 USB 芯片端口或其他型号的 USB-C 不能据此推断支持 HID。

## 合版拨档验证

[官方引脚表](https://docs.m5stack.com/en/chain/Chain_DualKey#pinmap)将 `SWITCH_1` 和 `SWITCH_2` 分别标为 GPIO8、GPIO7 的输入；[官方出厂固件指南](https://docs.m5stack.com/en/guide/chain_dualkey/usage)列出中档 `OFF USB` 与两侧 `BLE / Wi-Fi`。中档在拔掉 USB 后会关机，插 USB 时可正常工作。

[官方原理图 V1.5](https://m5stack-doc.oss-cn-shenzhen.aliyuncs.com/1176/Chain_DualKey_SCH_V1.5_20250725_2025_07_25_16_06_51.pdf) 的 Power 页显示拨档接电池供电控制和 GPIO 检测，USB D+/D− 直接走原生 USB，不经过拨档。插着 USB 时板子从 VBUS 供电。合版只读取档位；照[官方固件](https://github.com/m5stack/M5DualKey-UserDemo/blob/main/main/main.cpp)以 12 位 ADC 原始值 2000 为阈值。`2.01` 中档为工作，GPIO8 默认作为左配置档，GPIO7 默认作为右保留档。官方资料标注两路检测脚。`2.01` 实物上，用户已确认左档短按 Key2 会切换蓝／紫模式灯；Mac 的 USB 键盘实例在测试前后未变。配置档长按 Key2 后松手才开一次限时配对窗口，返回中档关闭窗口并保留已建立的 BLE 连接。阶段一测试版的拨档行为保持现状。

## 实物确认记录

| 检查 | 当前结果 |
| --- | --- |
| 包装、底壳写明 Chain DualKey / C147 | 待实物确认 |
| 按键对应官方图 | 已按挂绳孔方向验证两键操作 |
| 板卡修订号、是否与官方当前原理图一致 | 待实物确认 |
| USB-C 数据连接 | 已在 Mac 上枚举为键盘 |
| Mac ROM 下载模式检测为 ESP32-S3，Flash 容量 8MB | 已确认 |
| 原固件整片备份 | 读取及校验通过；未验证恢复出厂 |
| 公司允许该自定义 HID 设备接入 | 待确认 |

不凭 USB 外观或设备名判定型号。ROM 工具确认芯片也不能单独确认板上引脚。

## 进入与退出下载模式

官方方法：拔下 USB-C，侧边开关置中，按住 Key1 插入 USB-C，然后松开 Key1。HID 固件不暴露串口，之后重新烧录也需这个方法。

恢复正常启动：开关置中，拔下并重插 USB-C，**不要按住 Key1**。若实际设备与上述操作不符，先停止并核对型号，勿盲试其他 GPIO。
