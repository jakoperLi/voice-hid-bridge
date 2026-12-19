# DualKey Voice 合版

适用于 M5Stack Chain DualKey / C147（ESP32-S3，8 MB）和 Apple Silicon Mac。压缩包根目录的 `VERSIONS.txt` 记录 App 和固件的版本。

- `DualKey Voice.app`：在 Mac 上运行，点击右上角菜单栏图标打开。此包使用本地临时签名，未公证；也可从源码在自己的 Mac 上构建。首次使用时按系统提示允许蓝牙和麦克风；Apple 识别另需语音识别权限。换 App 版本前，退出旧版并复制尚未发送的预览文字。
- `firmware/`：C147 合版镜像及 `SHA256SUMS`。升级时在源码工程内用 `scripts/upload-dualkey-voice.sh`，它会在烧录前校验镜像。不要把镜像烧到全尺寸 ESP-KeyBoard，也不要用整片合并镜像代替日常升级。
- `docs/dualkey-voice-protocol.md`：Mac 到 DualKey 的 BLE 协议，供维护时查阅。

## 使用包内的固件镜像

首次烧录前，用源码工程的 `bash scripts/setup.sh` 安装工具，并按源码中的 `docs/flashing.md` 核对型号、读取和保留旧固件备份。将包内 `firmware/` 整个复制成源码工程下的 `artifacts/m5stack-dualkey-voice-2.09/`（目录中直接放 `SHA256SUMS` 与四个 `.bin` 文件）。语音固件 2.09 若已刷入，不用重复这一步。

将拨档居中，拔下 USB，按住远离挂绳孔的 Key1 插回，插好后松手。确认新出现的 `/dev/cu.usbmodem…` 端口属于 C147，再运行下列命令，把示例串口替换成实际值：

```sh
PORT=/dev/cu.usbmodemACTUAL
bash scripts/upload-dualkey-voice.sh "$PORT" 2.09
```

写入校验完成后，保持中档，不按键拔插，确认设备重新出现为 `DualKey C147 Voice Bridge` 标准 USB 键盘。

## 首次配对与使用

1. 将 DualKey 的 USB 接到需要接收键盘输入的电脑。用 Mac 上的 Docker 桌面做实验时，插在运行浏览器的 Mac；测试公司的 ETX 时，插在获准使用的瘦客户端。
2. 首次配对：拨到左档，按住靠挂绳孔的 Key2 至少两秒再松手，灯闪后在 App 里选「配对此设备」。已配对设备通常能自动重连。使用时拨回中档。
3. 在目标电脑上点进空白测试文档，打出一两个 ASCII 字符确认焦点。若要打中文，先用普通键盘验证 `Ctrl+Shift+U` → 松开 → `4e2d` → 空格，预期得到「中」。通过后，在 App「通用 → USB 打字」选中英混合和「自动 · 优先快档」。若目标出现漏字，在同一面板试保留中文等待的 5 ms 档或 20 ms 兼容档。
4. 在「设备 → 听写输出」选「直接打字」。首次测试请关闭「允许用录音键发回车」。默认是按住 Key2 录音，等录音灯亮后说话，松开后输出。在中档，默认 Key1 短按退格、长按连删。

要自定义快捷键，在「设置 → 设备」选档位并点击键帽，把动作改为「自定义快捷键」，选好组合键后保存。

识别引擎可选 Apple 本机或 Whisper（需要在 Mac 上配置本地 `whisper-cli` 和多语言模型）。Apple 联网测试是主动启用的选项，只生成预览。

如果显示「USB 输出完成」但目标没字，先检查光标：在同一台 Mac 上测试时，发送前让浏览器成为前台并点击编辑区，录音使用实体键，送字时别切回 App。如果出现 `4e2d` 等裸码，先停用中文输出，检查目标应用是否支持该快捷键。Docker 的结果不能替代真实 ETX 验收。
