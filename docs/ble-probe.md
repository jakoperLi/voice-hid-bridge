# Mac → DualKey：先验证文字传输

这是一份独立的 BLE 测试固件，用一条已知的中英混合文本模拟识别结果。Mac 手动发起一次发送；DualKey 回报事务编号、收齐的字节数和板端计算的 CRC32。BLE 测试、USB 键盘输出、真实 ETX 中文输入是三个独立的验收项。

2026-12-05 实测：Mac 经系统授权后与 C147 完成两次独立连接和发送。两次均收到 90 字节、9 包的样本，CRC32 均为 `00E68ED8`；含扫描和连接分别耗时 2.02 和 1.97 秒。测完已恢复并校验 `1.01`，Mac 再次将设备识别为 USB 键盘。

## 预期结果

```text
中文测试 Scala NoC RC32 Kalman — 你好，DualKey ☕
第二行 dependency / package
```

样本为 90 个 UTF-8 字节，预期 CRC32 `00E68ED8`。Mac 分 9 个包发送（开始包、7 个数据包、结束包），逐包等写入确认，最后读取板端回执。只有收到完成状态，且事务编号、长度和 CRC 全部一致才显示通过。缺失、乱序或重复的数据包会被拒绝；断开时设备清空当前事务，Mac 不自动重发。

这只验证字节传输，不验证语音识别或 ETX。测试版无需配对，命令只发送上述内置样本；不要用于传输业务文本。它没有 USB 键盘功能，日常 ETX 测试继续使用原来的 `1.01` 镜像。

## 本地构建和自测

在项目根目录运行：

```sh
bash scripts/test-ble-probe.sh
bash scripts/build-ble-probe.sh
```

测试覆盖 Mac 分包、已知 CRC，以及板端收齐、缺包、重复包、偏移跳跃、事务不匹配和断开清理。真正的无线传输需要板子运行测试固件。

## 上板验证与恢复

只在自己的 Mac 和 DualKey 上做。先核实已有原厂整片备份，保留 `artifacts/m5stack-dualkey/` 里的 `1.01` 阶段一应用镜像。有需要时先核对 [下载模式与芯片检查](flashing.md)。

1. 让 DualKey 进下载模式：侧面拨到中间，拔掉 USB，按住离挂绳孔较远的 Key1 插回 Mac，松开 Key1。核对串口和 ESP32-S3、8 MB Flash。
2. 在项目根目录写入测试应用。以下 `PORT` 用实际串口替换；只写应用区。

   ```sh
   PORT=/dev/cu.usbmodemACTUAL
   (cd artifacts/m5stack-dualkey-ble-probe && shasum -a 256 -c SHA256SUMS)
   python3 scripts/esptool.py --chip esp32s3 --port "$PORT" \
     --before no-reset --after watchdog-reset write-flash \
     0x10000 artifacts/m5stack-dualkey-ble-probe/m5stack-dualkey-ble-probe.ino.bin
   ```

3. 打开 Mac 蓝牙。保持 DualKey 插 USB 供电，运行 `bash scripts/ble-probe-mac.sh`。脚本从桌面启动测试应用，首次运行时允许蓝牙访问；如果等授权时已经超时，点允许后再跑一次。在附近只有一台刷了此测试版的设备时测。应显示 `通过：ESP32 确认收到 90 字节，CRC32 00E68ED8 一致`。可再手动执行一次，检查断开后能建立新事务。
4. 测毕，让 DualKey 进下载模式并核对当次实际串口。此测试版实测仍保留 USB Serial/JTAG，可在该串口用 esptool `--before usb-reset --after no-reset flash-id` 进入下载模式并核对设备；如果无法连接，再用 Key1 重插。用原 `1.01` 镜像恢复 USB 键盘：

   ```sh
   PORT=/dev/cu.usbmodemACTUAL
   (cd artifacts/m5stack-dualkey && shasum -a 256 -c SHA256SUMS)
   python3 scripts/esptool.py --chip esp32s3 --port "$PORT" \
     --before no-reset --after watchdog-reset write-flash \
     0x10000 artifacts/m5stack-dualkey/m5stack-dualkey.ino.bin
   ```

   在 Mac 上切到 ABC／英文，在空白文档短按一次 Key2，应输入 `Hello World 123`。

## 实验协议

专用服务 UUID `BA361745-D28B-4902-A5B8-646D6C2411A0`。末尾 `A1` 的特征用于带回应写入，`A2` 的特征用于读取回执。每次连接只接收一个事务，最多 2048 字节。每包不超过 20 字节，多字节整数按小端编码：

| 消息 | 格式 |
| --- | --- |
| 开始 | `01` + 事务号 `u32` + 总字节数 `u16` |
| 数据 | `02` + 事务号 `u32` + 字节偏移 `u16` + 1–13 个字节 |
| 结束 | `03` + 事务号 `u32` |
| 回执 | 版本 `01` + 状态 `u8` + 事务号 `u32` + 已收字节数 `u16` + CRC32 `u32` |

状态 `00` 待接收、`01` 接收中、`02` 收齐、`03` 拒绝。CRC32 仅在收齐时有效，用于识别传输差错。正式版仍需设计授权设备、加密、取消，以及 BLE 接收确认与实际键盘输出确认。
