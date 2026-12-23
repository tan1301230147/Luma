# Luma

[下载安装](#下载) · [第一次对话](#第一次对话) · [English](#english)

Luma 是一款在自己设备上运行的 AI 聊天助手，支持 Android、Windows、macOS 和 Linux。用自己的供应商账号提问、阅读文档、比较不同版本的回答。Rust 核心在本机处理上下文选择、请求调度、Markdown 解析、用量计算和文件读写。

**长文读到哪里，就停在哪里。** 生成中向上翻阅，后续文字会在下方继续追加。想看最新内容时，点一次向下箭头即可。宽窗口还能并排查看会话、回答和预览。

![在 Windows 上并排查看会话、Mermaid 路线图与 HTML 行程卡片](screenshots/workspace.png)

截图和动图来自当前开发版的 Windows 隔离环境。问题、回答、凭据和用量均为演示数据。下载链接指向最新已发布版本，界面和功能可能有差异。

## 下载

**[下载未稳定测试版](https://github.com/tan1301230147/Luma/releases)**　从 `0.2.2` 起重新编号，沿用原 2.x 的 `v2` 数据目录。部分系统会将其视为降级，安装前请先备份。请使用同一预发布页面中的安装包和校验清单。

`0.x` 表示未稳定。新增功能升第二位（如 `0.2.2 → 0.3.0`），可能包含破坏性 API 变更。修复和小改进升第三位（如 `0.2.2 → 0.2.3`），原则上保持兼容。进入 `1.x` 的时间由项目负责人决定。

下表为最近的正式版下载。

| 平台 | 下载 |
| --- | --- |
| Android | [![Android APK · ARMv8](screenshots/download/Luma-Android-arm64-v8a.apk.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-arm64-v8a.apk)<br>[![Android APK · ARMv7](screenshots/download/Luma-Android-armeabi-v7a.apk.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-armeabi-v7a.apk)<br>[![Android APK · x64](screenshots/download/Luma-Android-x86_64.apk.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-x86_64.apk) |
| Windows | [![Windows 安装版 · x64](screenshots/download/Luma-Windows-x64-setup.exe.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-setup.exe)<br>[![Windows 便携版 · x64](screenshots/download/Luma-Windows-x64-portable.zip.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-portable.zip)<br>[![Windows 安装版 · ARM64](screenshots/download/Luma-Windows-arm64-setup.exe.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-setup.exe)<br>[![Windows 便携版 · ARM64](screenshots/download/Luma-Windows-arm64-portable.zip.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-portable.zip) |
| macOS | [![macOS DMG · Apple 芯片](screenshots/download/Luma-macOS-arm64.dmg.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-arm64.dmg)<br>[![macOS DMG · Intel x64](screenshots/download/Luma-macOS-x64.dmg.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-x64.dmg) |
| Linux | [![Linux AppImage · x64](screenshots/download/Luma-Linux-x64.AppImage.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.AppImage)<br>[![Linux DEB · x64](screenshots/download/Luma-Linux-x64.deb.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.deb)<br>[![Linux RPM · x64](screenshots/download/Luma-Linux-x64.rpm.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.rpm)<br>[![Linux AppImage · ARM64](screenshots/download/Luma-Linux-arm64.AppImage.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.AppImage)<br>[![Linux DEB · ARM64](screenshots/download/Luma-Linux-arm64.deb.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.deb)<br>[![Linux RPM · ARM64](screenshots/download/Luma-Linux-arm64.rpm.svg)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.rpm) |

多数 Android 手机和平板选 **ARMv8**，Intel 或 AMD 处理器的 Windows 电脑选 **x64 安装版**。

[版本记录](CHANGELOG.md) · [全部版本](https://github.com/tan1301230147/Luma/releases) · [SHA-256 校验清单](https://github.com/tan1301230147/Luma/releases/latest/download/SHA256SUMS.txt)

## 第一次对话

1. 打开 Luma，点「配置供应商，开启对话」。选择 OpenAI、Claude 或 Gemini，核对地址和模型，填入该供应商的 API Key。
2. 选择「自定义」时，按供应商说明选择 OpenAI、Claude 或 Gemini 协议，填写基础地址和模型 ID。OpenAI 还可以选择 Chat Completions 或 Responses。保留地址中的版本路径，例如 `/v1`。可以拉取模型列表，也可以直接输入模型 ID。
3. 点「保存配置」，回到聊天页后输入问题，主动点发送。连接测试和正式对话都可能计费。演示中的本机地址只用于回放，请填写自己使用的服务地址。

**连接失败时**，先检查协议与基础地址是否匹配。鉴权失败时检查密钥和账号权限。模型列表拉取失败时，可先手填已有权限的模型 ID。发送前请再次核对供应商。

**从配置到第一条回答 · 上翻暂停，点箭头回底 · 对比并选择回答版本**

<p align="center">
  <img src="screenshots/first-message.gif" width="272" alt="选择自定义供应商并收到第一条回答">
  <img src="screenshots/reading.gif" width="272" alt="阅读早先段落时暂停跟随，然后回到最新内容">
  <img src="screenshots/compare.gif" width="272" alt="生成第二版，在两个版本之间切换并采用第一版">
</p>

## 阅读、提问与核对用量

**确认供应商和模型 · 阅读一段中文回答 · 按章节跳读**

<p align="center">
  <img src="screenshots/setup.png" width="272" alt="首次配置页">
  <img src="screenshots/chat.png" width="272" alt="南京傍晚散步路线">
  <img src="screenshots/reader.png" width="272" alt="沉浸阅读中的章节目录">
</p>

**根据附件整理表格 · 并排比较回答 · 查看单次请求明细**

<p align="center">
  <img src="screenshots/attachment.png" width="272" alt="从 Markdown 笔记中提取阅读时间">
  <img src="screenshots/versions.png" width="272" alt="两条散步路线的回答版本">
  <img src="screenshots/usage.png" width="272" alt="输入、输出、缓存和费用明细">
</p>

- 回答下方依次显示总用量、金额、用时和输出速度（tok/s）。1K 等于 1,000 Tokens。点用量或用时查看精确数量，点金额核对算式。点「查看请求明细」可逐笔核对。实际费用以供应商账单为准。
- Mermaid 流程图可切换源码并放大。HTML 代码块可在本机静态预览，脚本、图片和交互表单不运行。
- Luma 在本机以明文保存密钥、配置、普通聊天历史和用量记录。发送时，问题、相关历史、附件和指令会交给所选供应商。临时对话仍记录用量。普通对话默认在本机保留 7 天的请求、提示词、响应与工具记录，可按对话关闭或清除。在「管理与导出」中可预览并保存对话 ZIP。分享前请核对个人信息。

## English

Luma is a personal chat app for **Android, Windows, macOS and Linux**. Its Rust core handles context selection, request scheduling, Markdown parsing, usage accounting and storage on your device. Flutter renders the interface. [AIMux](https://github.com/arcships/aimux) connects to your chosen model provider.

Starting with 0.2.2, Luma uses 0.x for unstable builds and keeps the existing v2 data folder. Back up your data before installing. For test builds, use the packages and checksums on the same pre-release page.

[Download a release](https://github.com/tan1301230147/Luma/releases) · [Stable release checksums](https://github.com/tan1301230147/Luma/releases/latest/download/SHA256SUMS.txt)

1. Open provider setup on the welcome screen. Select a preset, check the destination and enter your own API key.
2. For a custom provider, choose OpenAI (Chat Completions or Responses), Claude or Gemini, enter the base URL including its version path and choose or type a model ID. The loopback address in the demo is a local test fixture.
3. Save, return to chat and send your first message. If the model list fails to load, enter a model ID manually. For authentication errors, verify your key and model access. Check the protocol and URL if the connection fails.

Scroll up to read while a reply continues. Tap the down arrow to follow it again. Compare two answers side by side, choose which version to keep in context and inspect the requests behind each total. The screenshots and recordings above use synthetic data from the Windows development build. Published releases may differ.

**Privacy and cost**

Keys, configuration, regular conversations and usage records are stored locally in plain text. Sending a message shares the prompt, relevant history, instructions and attachments with your selected provider. Tests and messages can incur charges. Temporary chats still record usage. For regular chats, Luma keeps request parameters, prompts, responses and tool activity locally for seven days by default. You can disable recording or clear these records per chat. Review the ZIP preview before sharing an export.

## 许可 / License

Luma 自有代码保留 [MIT 许可](LICENSE)。包含 [Prism UI](https://github.com/chen08209/prism_ui) 的组合应用按 [GNU GPL v3](notices/prism_ui-GPL-3.0.txt) 分发。分发编译产物时请同时提供对应版本的完整相应源码、构建脚本及[第三方声明](notices/prism_ui-NOTICE.txt)。其他组件的许可见 [notices](notices/)。

Luma’s own code remains available under the [MIT license](LICENSE). The combined application incorporating Prism UI is distributed under [GNU GPL v3](notices/prism_ui-GPL-3.0.txt). When redistributing binaries, provide the corresponding source for that build, including build scripts and [third-party notices](notices/).
