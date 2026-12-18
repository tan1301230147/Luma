# Luma

Luma 是一款面向 Android、Windows、macOS 和 Linux 的个人 AI 助手。接入自己的 OpenAI、Claude、Gemini 等模型服务，就能在同一段对话里读文档、问图片、比较不同模型的回答。

长回复可以按目录跳读，选中一段就能继续追问。聊天记录保存在本机，每条回答下方都能查看用量和费用。

<p align="center">
  <img src="screenshots/chat.png" width="31%" alt="Luma 中文对话">
  <img src="screenshots/reader.png" width="31%" alt="沉浸阅读与章节目录">
  <img src="screenshots/usage.png" width="31%" alt="用量与费用">
</p>

## 下载

| 平台 | 设备 | 最新版 |
| --- | --- | --- |
| Android | 主流手机和平板 | [ARM64 安装包](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-arm64-v8a.apk) |
| Android | 其他设备 | [ARMv7](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-armeabi-v7a.apk) · [x86_64](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-x86_64.apk) |
| Windows | Intel / AMD | [安装版](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-setup.exe) · [便携版](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-portable.zip) |
| Windows | ARM64 | [安装版](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-setup.exe) · [便携版](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-portable.zip) |
| macOS | Apple 芯片 | [下载 DMG](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-arm64.dmg) |
| macOS | Intel | [下载 DMG](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-x64.dmg) |
| Linux | x64 | [AppImage](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.AppImage) · [DEB](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.deb) · [RPM](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.rpm) |
| Linux | ARM64 | [AppImage](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.AppImage) · [DEB](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.deb) · [RPM](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.rpm) |

[全部版本](https://github.com/tan1301230147/Luma/releases) · [校验文件](https://github.com/tan1301230147/Luma/releases/latest/download/SHA256SUMS.txt)

## 项目动机

在手机上读一篇还在生成的长回答时，最容易打断思路的事，就是刚翻到前面，页面又跳回了末尾。Luma 把阅读位置交给你。往上翻就停在原处，想看最新内容时再回到底部。

同一个问题也常常值得换个模型问一遍。Luma 会保留不同版本，方便你对照答案、查看花费，再选一个版本继续聊。

## 技术选型

Luma 使用 Flutter 构建跨平台界面，Riverpod 管理应用状态，Rust 负责本地排版解析和计算，各平台通过 [AIMux](https://github.com/arcships/aimux) 接入模型服务。

## 许可

[MIT](LICENSE)
