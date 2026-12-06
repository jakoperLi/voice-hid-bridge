# 独立 USB 诊断固件的构建验证

这里记录早期 USB 诊断固件 1.01 的构建。合版 App 1.13 与固件 2.07 的现状见[兼容性记录](compatibility.md)。

新建的 `m5stack-dualkey` 固件通过 ESP32-S3 编译和链接。原 `phase1` 固件及 ESP-KeyBoard 扩展仍使用各自的文件。

## 已通过

- `bash scripts/test.sh`：可移植 C++ 编码器、队列和按键逻辑通过 Clang C++17、`-Wall -Wextra -Werror -pedantic` 及 AddressSanitizer / UndefinedBehaviorSanitizer 检查。
- 对全部 95 个可打印 ASCII 字符用独立 USB-US 映射反向比对；七组测试的 Unicode 序列解码回原文。
- 拒绝 CR/LF/Tab/Esc、C1 控制、无效码位、超长队列；禁止直接构造 Enter 或任意 Ctrl 快捷键报告。
- 验证报告按下/释放时间、32 位时钟回绕、传输延迟、按下后失败、释放重试、中途取消、断线不重放。
- 验证上电持键不发送、松开后门控、消抖、短按/长按、发送中原始按下立即中止。
- Python 三项文本比对测试通过：精确匹配、漏字/重复/乱序/尾随空白检测、不进行 Unicode 归一化或全半角替换。
- Shell 脚本语法检查通过。

## DualKey 固件构建

`bash scripts/build-dualkey.sh` 构建通过，退出码为 0。

USB 版本 `1.01` 的程序存储占用 350135 字节，静态 RAM 占用 40176 字节。

产物位于 `artifacts/m5stack-dualkey/`，包括应用、引导程序、分区表和 8 MB 合并镜像。同目录的 `SHA256SUMS` 记录四个镜像的校验值。

为适配无 Rosetta 的 M3，本机从 Arduino 官方 ctags 5.8-arduino11 固定提交 `abc8fca7499f44c725122881cd380a88c37abe0e` 构建 ARM64 版，并重命名其旧属性宏以兼容当前 macOS SDK；源码包 SHA-256 已校验。该步骤已纳入安装/构建脚本。

固定环境：Arduino CLI 1.3.1、Arduino-ESP32 3.3.2、Adafruit NeoPixel 1.15.2；ESP32-S3、8MB Flash、无 PSRAM、原生 USB-OTG、HID only。

## 未执行

新版的空闲重连、实物中止、LED 状态，以及 ETX 文字输入、远程时序和中文兼容性待测。原固件备份、两次写入校验、Mac 上的 USB 枚举和 ABC／英文试打已有实物记录。 [兼容性记录](compatibility.md)
