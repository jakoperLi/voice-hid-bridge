# Docker Linux 输入测试台

这个测试台用 Debian、GTK 3、VTE 和 noVNC 模拟“USB 键盘 → 浏览器 → Linux 应用”。无需修改公司瘦客户端或 CentOS。Docker 测试不代表真实 ETX 的快捷键转发或输入法兼容性。

## 启动

需要支持 `docker build` 和 `docker run` 的本机 Docker（建议 Engine 28 或更新），首次构建需下载镜像和 Debian 软件包。在项目根目录运行：

```sh
docker build -t dualkey-etx-lab:local lab/docker
docker run --rm --init --name dualkey-etx-lab \
  --cap-drop=ALL --security-opt=no-new-privileges \
  -p 127.0.0.1:6080:6080 dualkey-etx-lab:local
```

用浏览器打开 `http://127.0.0.1:6080/vnc.html?autoconnect=1&resize=scale`。测试台没有登录界面，请保留 `127.0.0.1` 绑定。DualKey 插在**运行浏览器的电脑**，无需向容器传入 USB 设备。

若 Docker 跑在自己有权访问的另一台 Linux 机器上，保留该机器的回环绑定，从浏览器所在电脑用 `ssh -N -L 6080:127.0.0.1:6080 用户名@Linux主机` 转发。测试完在运行容器的终端按 Ctrl+C。

## 实物验证：合版 App + C147 固件

1. 在浏览器选择「图形编辑器 · GTK 3」，点击空白编辑区。用普通键盘试 `Ctrl+Shift+U` → 松开 → `4e2d` → 空格。应只出现「中」。在「终端编辑器 · VTE / nano」里也可单独验证；终端面板打开的是测试文件，没有 shell 提示符。
2. 在 Mac 的 App 中先完成配对，拨回中档，「设备 → 听写输出」选使用实体键时「直接打字」，保持提交回车关闭。先在 ASCII 档验证英文；普通键盘单字通过后，选「通用 → USB 打字 → 中英混合」，使用自动速度；若快档漏字，试保留原中文等待的 5 ms 或 20 ms 兼容档。
3. 点回浏览器的空白编辑区。按住靠挂绳孔的 Key2，等录音灯亮，再说「中文测试，Scala」，松手等输入完成。尝试用另一键退格，长按应连删，松手应停止。用「点按录音」时则短按开始、再短按停录。
4. 若 App 显示「已完成 USB 输出」但空白区没字，检查浏览器在前台、noVNC 内编辑器有光标；测试期间别点 App。若出现裸露的 `4e2d`，用普通键盘复测 Unicode，再核对输入法、布局和打字速度。

## 实物验证：独立 USB 固定文本固件

用固件 `1.01` 时无需运行 App。居中接入 USB、用 ABC／英文输入源、关闭 Caps Lock，等待键盘就绪。空白区短按 Key2 应得到 `Hello World 123`；短按 Key1 切到测试 2，再短按 Key2 应得到「中」。这些手势仅用于独立诊断版；合版中相同按键主要用于听写和退格。

## 自动回放

构建上述 `dualkey-etx-lab:local` 镜像后，从项目根目录运行：

```sh
DUALKEY_DOCKER=1 bash scripts/test-dualkey-voice.sh
```

Mac 程序生成分包，固件控制器的本机测试驱动生成 HID 报告。独立的无网络容器在 GTK 3 和 VTE 回放并比较收到的文字，另验证禁用系统自动重复时的长按连删，并在 GTK 和 VTE 验证新版中文快档。此测试不经过浏览器、实体 BLE／USB 或麦克风，不要求启动前面的可视容器。
