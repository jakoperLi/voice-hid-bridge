# ESP-KeyBoard S3 文字输入扩展

本扩展用于乐鑫 **ESP32-S3-KBD-KIT**。Mac 负责录音、识别和编辑，键盘在 USB 模式下接收 BLE 文字并输出 USB HID。原厂 BLE 键盘模式仍由官方代码处理。两种模式通过原有切换方式切换，切换后键盘重启，不能同时作为 BLE HID 键盘和文字接收器。请勿使用 C147 镜像。

## 源码与状态

官方源码：[espressif/esp-iot-solution/examples/keyboard](https://github.com/espressif/esp-iot-solution/tree/4962410c80a51cd5822da1d8d2041eb4285265f1/examples/keyboard)，固定提交 `4962410c80a51cd5822da1d8d2041eb4285265f1`，使用 `esp32_s3_kbd_kit`。

`esp32-firmware/esp-keyboard-upstream/` 包含官方原始源码和许可证；扩展目录的 `upstream-lock.json` 保存逐文件 Git blob 校验值。`esp-keyboard-extension/` 提供引擎、单任务 USB 输出和 `upstream.patch`。准备脚本生成独立目录，不改用户原来的键盘源码。

已通过 Swift / C++ 分包互通、主机仲裁测试和 ESP-IDF 5.3.4 整机编译链接。首次实机写入使用 Xtensa GCC 13.2.0、TinyUSB 0.19.0~3、led_strip 3.0.3、keyboard_rgb_matrix 0.2.0 和 cmake_utilities 0.5.3。离线构建时将组件放入工程 components，显式为 lamp_array_matrix 和 keyboard_rgb_matrix 加入 espressif__led_strip 依赖。

实测板物理 Flash 为 4 MB，原镜像按 2 MB、DIO、80 MHz 配置。为兼容原分区，选择 CONFIG_PARTITION_TABLE_SINGLE_APP、CONFIG_COMPILER_OPTIMIZATION_SIZE 和 WARN 日志，保持原镜像参数。应用大小 642384 字节，仅写入原 1 MiB factory 分区（0x10000），写入哈希校验通过。看门狗复位后 macOS 重新枚举为 Espressif HID Demo（303A:8000）。其他板请先备份并读取实际分区，不要直接套用地址。

## 使用方式

1. 使用启用 `VHB_BLE_TEXT` 的 S3 工程和本次修改后的 Mac 源码。已安装的旧 App 不包含此设备支持。USB 线接收文字的电脑，Mac 通过 BLE 连接。
2. 在 USB 模式同时按住 **Fn、左 Shift、右 Shift** 至少 2 秒，全部松开。配对窗口开放 60 秒。按键仍按官方键位透传，请先选一个安全的空白输入框。右 Alt 背光蓝闪表示等待配对，成功后绿灯亮 2 秒，超时或保存失败红灯亮 2 秒。正常自动重连不提示。
3. 若 Mac 记住了另一台键盘，在听写页或「设置 → 通用」点「搜索其他键盘」。在听写页确认设备后点「配对此设备」。App 按外设标识保存密钥，一次连接一台，记住最后成功授权的设备。搜索时可用「重新连接已配对键盘」返回。
4. 连接后设置自动切换为「S3 键盘 / 通用」。在「S3 键盘」选编码、速度，先验证 ASCII，再验证目标 Linux 应用支持 Ctrl+Shift+U。新固件与新 App 同时启用以下快捷键，旧版仍可在听写页手动发送。
   - 单独按住右 Alt 约 0.3 秒，等 Mac 开始录音后说话。松开自动识别并输入，不回车。Apple 联网测试仍只预览，录音上限 110 秒。组合键会中止录音并恢复普通 Alt。未连接时右 Alt 正常使用。
   - 先按 Fn 再按 U，在「仅 ASCII」和「全部使用 Unicode 码位」间切换，听写页显示当前编码。手选「中英混合」后第一次切到 ASCII。S3 单独记住编码，首次沿用已有设置。仅 ASCII 不接受中文，文字会保留在预览。
   - 原键盘的手动 Enter、媒体键、灯光和其余 Fn 功能继续走原逻辑。切换编码不改变 USB 输入目标。
5. 右 Alt 背光在 Mac 确认录音后红色常亮，松开等待识别、接收文字时黄色呼吸，USB 输入时绿色常亮，空闲恢复原灯效。新版状态灯独立于背光开关：关闭背光后仅提示期间给灯带供电并点亮右 Alt。开启背光时覆盖本地 RGB 或主机 LampArray 的右 Alt 颜色，结束后恢复。
6. 录入期间按任意实体键可中止。USB 挂起、断开、BLE 会话丢失和 Caps Lock 也会中止。不能撤回已到达主机的字符。ETX 和 IBus 对 Unicode 输入的限制仍适用。

### macOS 本机中文输入（App 1.23 + S3 Mac 版固件）

USB 接 Mac，在系统设置的键盘输入源中添加并选中 Unicode Hex Input（Unicode 十六进制输入），再到「S3 键盘 → 输入编码」选择 macOS。先在空白文本编辑文档试「中文 Scala 123」。英文使用普通美式键位，其他字符由键盘按住 Option 输入每个 UTF-16 单元的四位十六进制数字。使用错误的输入源可能出现特殊符号。此模式不使用剪贴板。Fn + U 会离开此模式，重新进入请用 App。回到 ETX 前将编码改回中英混合或全部码位。

协议：S3 模式 5 的状态字节 3 位 5 表示支持 Begin 策略 3；不表示允许回车。旧版 S3 和 DualKey 不发送此策略。模拟测试已覆盖 Option 持续按下和取消释放；真实应用需实测。

### 右 Alt 不亮时

S3 默认键位从空格往右依次是右 Alt、Fn、右 Ctrl，Fn 键帽可能印的是 Win。USB 模式下，**先按住 Fn，再点一次 End**（↑ 右边），可在键盘自带 RGB 和电脑控制的 LampArray 之间切换。此选择会保存，烧录应用分区后仍保留。切换后按几个字母观察灯效；如果背光已关闭，用 Fn + 空格打开。Fn + 空格只切换背光开关，不切换控制方式。两者均为切换操作，重复按会切回原状态。

## BLE 与 USB 设计

- USB 初始化时启动 NimBLE，使用单独保存的静态随机地址和 `vhb_text` NVS 命名空间。复用 [v1 协议](dualkey-voice-protocol.md) 的 A0 服务、A1 加密写入和 A2 加密状态读取。状态 mode=5 表示 ESP-KeyBoard。Mac 跳过灯光、布局、录音键提交设置。
- 使用系统加密连接和 16 字节应用令牌。首次登记或替换令牌需要上述实体手势。无屏配对无法核对数字，请只在可信环境开启配对。25 秒无有效写入的连接会被断开。
- Mac 手动任务的最高位为 1。录音任务使用键盘生成的低位任务号，只有松开后才接受对应的文字。复用 `voice.h` 的鉴权后分包处理、长度、偏移、CRC、UTF-8、编码预检和调度。每段最多 1024 字节、2048 个键击。BLE 回调仅排队，状态通过快照读取。USB 任务优先处理实体扫描和报告，先释放自动按键再恢复手动报告。断线或跨 USB 会话的旧帧不续发。
- 代码以固定的上游版本为基线，未读取已有键盘中的厂商固件或个人改键。请按实际硬件核对版次、Flash、PSRAM、分区及自定义键位。

## 生成与构建

在项目根目录执行：

```sh
bash scripts/test.sh
bash scripts/test-esp-keyboard.sh
python3 scripts/prepare_esp_keyboard.py --offline
```

生成 `build/esp-keyboard/examples/keyboard/`，保持本地组件的相对路径。已有输出目录不会被覆盖；可用 `--output build/esp-keyboard-next` 生成新目录。上游源文件已随包提供，准备步骤可离线；ESP-IDF 和托管依赖仍需单独获取。

官方组件要求 ESP-IDF >= 5.2。启用已安装的兼容 ESP-IDF 环境后：

```sh
cd build/esp-keyboard/examples/keyboard
idf.py -D SDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.defaults.vhb" set-target esp32s3
idf.py menuconfig
idf.py build
```

以上命令适用于全新的生成目录和已有依赖的 ESP-IDF 环境。检查 `CONFIG_VHB_BLE_TEXT=y`，同时打开 NimBLE 的 HID 服务、安全连接和 NVS 配对持久化。生成的 `sdkconfig.defaults.vhb` 提供这些设置。未加载该文件时两个扩展默认都关闭，保留官方实现。

若只测试旧原型，关闭 `CONFIG_VHB_BLE_TEXT`，在 `ESP KeyBoard Example` 打开 `Voice HID bridge: phase-one USB input probes (Fn+F6..F9)`，即 `CONFIG_VHB_PHASE1=y`。默认关闭，关闭时保留原实现。Flash、PSRAM 和分区设置按实物确认，不沿用 C147 的 8MB 参数，也不使用旧 `scripts/upload.sh`。

如已有脚本所需的 S3 编译器与 SDK，可运行 `python3 scripts/check_esp_keyboard_s3.py`，只将扩展 `.cpp` 编译为 Xtensa S3 目标文件，检查真实 FreeRTOS、TinyUSB 与 BSP 接口。这不代替完整工程构建和链接，不生成可烧录固件。

## 旧原型的 USB 模式控制（仅 VHB_PHASE1）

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

实物必须回归：正常键位、Enter、长按/组合键、超过六键的按下/释放、媒体键、按住修饰键不启动、自动 Ctrl+Shift+U 期间手动打断、取消无粘键、断线不重放。烧录校验不代表键位、蓝牙录音和 ETX 输入已通过实测。

上游灯效组件包含 QMK/GPL 来源，见官方 README；本包保留相关许可证，不改变原项目的许可条件。
