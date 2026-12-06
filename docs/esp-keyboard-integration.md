# ESP-KeyBoard S3 阶段一扩展

该参考扩展面向乐鑫 ESP-KeyBoard 的 **ESP32-S3 版本**。原键盘已可通过 USB 在瘦客户端手动输入。此扩展只验证 USB 注入逻辑，不能使用 C147 镜像，也不属于合版的语音工作流。

## 源码与状态

官方源码：[espressif/esp-iot-solution/examples/keyboard](https://github.com/espressif/esp-iot-solution/tree/4962410c80a51cd5822da1d8d2041eb4285265f1/examples/keyboard)，固定提交 `4962410c80a51cd5822da1d8d2041eb4285265f1`，使用 `esp32_s3_kbd_kit`。

`esp32-firmware/esp-keyboard-upstream/` 包含官方原始源码和许可证；扩展目录的 `upstream-lock.json` 保存逐文件 Git blob 校验值。`esp-keyboard-extension/` 提供引擎、单任务 USB 输出和 `upstream.patch`。准备脚本生成独立目录，不改用户原来的键盘源码。

扩展源码、离线准备、仲裁逻辑测试和 S3 扩展目标文件交叉编译已通过。**完整 ESP-IDF 工程的配置、编译与链接尚未执行，无可烧录的 S3 扩展镜像。** 本机没有完整 ESP-IDF 环境。实物修订、Flash/PSRAM、原固件版本和自定义键位仍须核对。

## 生成与构建

在项目根目录执行：

```sh
bash scripts/test.sh
python3 scripts/prepare_esp_keyboard.py --offline
```

生成 `build/esp-keyboard/examples/keyboard/`，保持本地组件的相对路径。已有输出目录不会被覆盖；可用 `--output build/esp-keyboard-next` 生成新目录。上游源文件已随包提供，准备步骤可离线；ESP-IDF 和托管依赖仍需单独获取。

官方组件要求 ESP-IDF >= 5.2。启用已安装的兼容 ESP-IDF 环境后：

```sh
cd build/esp-keyboard/examples/keyboard
idf.py set-target esp32s3
idf.py menuconfig
idf.py build
```

在 `ESP KeyBoard Example` 打开 `Voice HID bridge: phase-one USB input probes (Fn+F6..F9)`，即 `CONFIG_VHB_PHASE1=y`。默认关闭，关闭时保留原实现。Flash、PSRAM 和分区设置按实物确认，不沿用 C147 的 8MB 参数，也不使用旧 `scripts/upload.sh`。

如已有脚本所需的 S3 编译器与 SDK，可运行 `python3 scripts/check_esp_keyboard_s3.py`，只将扩展 `.cpp` 编译为 Xtensa S3 目标文件，检查真实 FreeRTOS、TinyUSB 与 BSP 接口。这不代替完整工程构建和链接，不生成可烧录固件。

## USB 模式控制

启用扩展后，**先按 Fn，再按 F 键，最后全部松开**。仅在 USB 模式保留以下组合；单独 F6–F9、手动 Enter、修饰键和原始键位保持。官方 Fn 是底排的 `MO(1)` 键。

| 组合 | 行为 |
| --- | --- |
| Fn + F6 | 下一组测试，1–7 循环 |
| Fn + F7 | 速度 20 → 10 → 5 → 20ms |
| Fn + F8 | 发送当前测试一次，全部松开后至少等 300ms |
| Fn + F9 | 取消；释放成功后确认故障 |
| 注入中按任意实体键 | 丢弃剩余自动文本，释放自动键，再转回手动输入 |

重启默认测试 1、20ms，不自动发送。测试 1 是 `Hello World 123`，测试 2 是「中」，其余见 [实测步骤](phase1-test-plan.md)。USB 挂起、断线或传输失败丢弃自动队列，重连不续发。故障确认后还需重新按 Fn+F8。原 FN+F1/F2 USB/BLE 键盘切换功能保留，阶段一探针只在 USB 模式工作。

状态选择目前输出到原固件日志；不新增 USB CDC，不修改 USB 描述符，保留原灯效，不能用 C147 的 LED 颜色判断本键盘状态。无日志时，正常重启回到测试 1/20ms，再数 Fn+F6/F7 次数。

## 手动输入与中止

沿用原扫描、键位、六键/NKRO/媒体报告和 USB 描述符。启用后，一个 USB 输出任务依次处理扫描事件、原始手动报告、自动报告；不会与旧输出任务竞争。队列满时等待，不静默丢弃松键报告。

开始注入前须全部松键。手动按下会取消自动队列，在发送原始手动报告前释放自动状态，再送出包含当前实体修饰键的原始报告。不直接合并两套修饰键，也不持续清空人仍按住的键。正常手动 Enter 允许使用；自动测试不含 Enter、Tab、Esc 或输入法切换命令。

USB 完成回调无法证明 ETX 正确收到文本。单报告等待上限 100ms，中止延迟还取决于调度、USB 和网络，未实测。离线时释放报告不能到达主机。已经输入的内容无法撤回；Unicode 中止可能留下预编辑，由人清理，不自动发 Esc/Backspace。

实物必须回归：正常键位、Enter、长按/组合键、超过六键的按下/释放、媒体键、按住修饰键不启动、自动 Ctrl+Shift+U 期间手动打断、取消无粘键、断线不重放。当前仅有逻辑测试，硬件全部 `NOT_TESTED`。

## 后续 BLE

当前没有自定义 GATT、录音或识别程序。官方 USB/BLE 是模式切换，不能直接当作“USB 键盘 + BLE 收文本”并发实现。阶段一通过后保持 USB 枚举，同时以 BLE 接收 Mac 数据，仍由同一输出任务执行；流控、去重和恢复另行实现。不要求改动瘦客户机或 CentOS。

上游灯效组件包含 QMK/GPL 来源，见官方 README；本包保留相关许可证，不改变原项目的许可条件。
