# 首次发布到 GitHub

用于上传的是源码目录。原开发目录带工具缓存、设备备份和历史镜像，建议每次用导出脚本生成一份干净的副本：

```sh
python3 scripts/export-source.py --output artifacts/github-next
cd artifacts/github-next/voice-hid-bridge
```

创建一个空的 GitHub 仓库，然后在上述目录运行下列命令。将远端地址替换为自己的仓库地址。先核对暂存清单，确认没有业务语音、记录或设备数据。

```sh
git init -b main
git add .
git diff --cached --stat
git commit -m "Initial import of DualKey Voice"
git remote add origin 'https://github.com/YOUR_ACCOUNT/voice-hid-bridge.git'
git push -u origin main
```

仓库暂不选项目级许可证，保留各[第三方许可和声明](../THIRD_PARTY_NOTICES.md)。`artifacts/` 只跟踪索引。安装 ZIP 可独立制作；公开分发固件二进制前，请先按第三方说明检查依赖许可。若暂时只发源码，不需要上传安装包。

推送后，Actions 会尝试构建 App 和运行测试。也可在 **Actions → Build and test → Run workflow** 勾选固件选项，编译三套 C147 固件。CI 不使用实体板、麦克风、Docker 桌面或 ETX 会话；这些按[兼容性记录](compatibility.md)单独验证。
