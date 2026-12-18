# Luma

[![Build and publish](https://github.com/tan1301230147/Luma/actions/workflows/release.yml/badge.svg)](https://github.com/tan1301230147/Luma/actions/workflows/release.yml) · [最新版本](https://github.com/tan1301230147/Luma/releases/latest) · [MIT](LICENSE)

Flutter + Rust 实现的个人 AI 客户端，支持 OpenAI 兼容 Chat Completions 和 Responses、流式 Markdown、代码高亮、多网关与逐次请求费用统计。

## 下载

| 平台 | 安装包 |
| --- | --- |
| Android | [![APK · ARMv8](https://img.shields.io/badge/APK-ARMv8-35865b?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-arm64-v8a.apk) [![APK · ARMv7](https://img.shields.io/badge/APK-ARMv7-35865b?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-armeabi-v7a.apk) [![APK · x64](https://img.shields.io/badge/APK-x64-35865b?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-x86_64.apk) |
| Windows | [![Setup · x64](https://img.shields.io/badge/Setup-x64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-setup.exe) [![Portable · x64](https://img.shields.io/badge/Portable-x64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-portable.zip) [![Setup · arm64](https://img.shields.io/badge/Setup-arm64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-setup.exe) [![Portable · arm64](https://img.shields.io/badge/Portable-arm64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-portable.zip) |
| macOS | [![DMG · Apple Silicon](https://img.shields.io/badge/DMG-Apple%20Silicon-434552?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-arm64.dmg) [![DMG · Intel](https://img.shields.io/badge/DMG-Intel-434552?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-x64.dmg) |
| Linux | [![AppImage · x64](https://img.shields.io/badge/AppImage-x64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.AppImage) [![deb · x64](https://img.shields.io/badge/deb-x64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.deb) [![rpm · x64](https://img.shields.io/badge/rpm-x64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.rpm) [![AppImage · arm64](https://img.shields.io/badge/AppImage-arm64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.AppImage) [![deb · arm64](https://img.shields.io/badge/deb-arm64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.deb) [![rpm · arm64](https://img.shields.io/badge/rpm-arm64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.rpm) |

[校验下载文件的 SHA-256](https://github.com/tan1301230147/Luma/releases/latest/download/SHA256SUMS.txt) · [全部版本](https://github.com/tan1301230147/Luma/releases)

Android 7.0 及以上，主流手机优先用 ARMv8。Windows 提供安装版和解压运行版，未做 Authenticode 签名。macOS 使用 ad hoc 签名，未经 Apple 公证。Linux 使用 Ubuntu 24.04 构建，需兼容的 glibc、GTK 3 运行环境。AppImage 需赋予执行权限。桌面版本首次发布，欢迎反馈兼容性问题。

## 配置文件与升级

**1.3.0 起所有平台使用明文 JSON，无需本机密码，不读取 1.2.x 加密数据。升级前请自行保留重要资料，升级后重新配置。** API Key、对话及用量记录保存在本机，任何有权限读取这些文件的人都可以查看，请勿上传、共享或提交真实配置。

参照 [config.example.json](config.example.json) 编辑。Android 在「设置 → 配置文件」导出到选定位置，编辑后再导入。桌面端在同一页面查看路径，编辑后点重新加载或重启应用。Windows 使用 %APPDATA%/Luma，Linux 使用 $XDG_CONFIG_HOME/Luma 或 ~/.config/Luma，macOS 使用应用容器下的 Library/Application Support/Luma。各平台可手动交换配置文件，默认不做云同步。

- `items` 为网关列表，`index` 从 0 开始。每项的 `url` 是完整 API 基础地址，`key` 是该网关的密钥，`model` 必须在 `models` 中。
- `responses` 设为 true 使用 Responses。按模型 ID 在 `reasoning` 里指定强度，在 `rates` 里设置每百万 Tokens 的输入、输出、缓存读、缓存写单价。留空对象使用自动参考价。
- 只导入可信来源的配置。检查网关网址后再使用，聊天上下文会发送到该地址。

## 快速开始

1. 左上角菜单打开抽屉，底部「设置」里切换跟随系统、浅色或深色。外观即时生效并单独保存。
2. 在「设置 → 供应商」选网关，填入网关 Base URL、API Key 和可选备注。协议为 OpenAI 兼容 Chat Completions 或 Responses。保留网关的版本路径，如 https://example.org/v1 。只支持 HTTPS，HTTP 仅供本机回环调试。切换供应商会重置当前网关表单，未保存时可返回放弃。
3. 模型区的「添加」和铅笔用于维护模型 ID 和费率，点选一个模型后测试连接、保存。首次安装预填 OpenAI、gpt-6.3-astra，另有 gpt-6.2-sol。两者是用户指定的可编辑 ID，是否支持取决于网关。升级 1.3.0 后需重新配置。
4. 点输入区供应商图标切换模型。同一网关的模型共用地址和密钥。点「添加网关」可另存一套供应商、密钥和模型。供应商预设只负责填入兼容地址，不会自动取得模型权限。
5. 输入框下方的推理选择按网关和模型记住。默认不发送强度。关闭、极低、低、中、高、超高对应 none、minimal、low、medium、high、xhigh。Chat 使用 reasoning_effort，Responses 使用 reasoning.effort。网关不支持时选默认。可在设置 → 助手中单独关闭工具。
6. 右上角加号气泡新建对话。左侧抽屉按日期显示最近 32 条会话，「聊天历史」可搜索或删除全部本机历史。回答支持标题、列表、任务、引用、行内代码、表格、围栏代码块、复制和离线高亮。图片与外链不自动加载，HTML 不执行。超大文档、未知语言及高复杂度代码会降级为普通文本。语言兼容别名不保证语法完全一致。

7. 流式回复默认跟随最新内容。向上翻阅即暂停跟随，手动滑到底部或点右下角向下箭头恢复。

## 外观、模型和价格

- 左上角打开抽屉，底部设置按通用设置、模型与服务、应用信息分组。主题外观提供实时预览、明暗模式、纯黑背景、6 种主题色、字号与浮动输入栏。关于 Luma 介绍应用、数据和技术。
- 供应商编辑连接参数，模型配置用于添加、重命名、移除和选择模型，助手设置作用于当前网关。点输入区推理按钮后拖动或点按滑块，右上角确认，左侧重置为默认后仍需确认。
- 模型价格内置 CC Switch 253 条公开基础费率。点同步图标更新，优先使用 HTTPS 加速前缀 https://gh-proxy.com/ 拼接 https://raw.githubusercontent.com/farion1231/cc-switch/main/src-tauri/src/database/schema.rs 。可更换可信的下载加速地址。加速失败依次尝试原始文件和 GitHub API，均失败保留上次可用价格。同步仅发送公开文件请求，第三方加速服务可以看到连接 IP，并可能缓存或改变数据。只解析价格表，不执行下载的代码。
- 参考表取自 https://github.com/farion1231/cc-switch/blob/4b713236095d02b0fa9c9183bb52c5a0f4b931e1/src-tauri/src/database/schema.rs 中的 pricing_data。价格匹配模型 ID 或带供应商前缀的末段。表内为基础费率，不包含长上下文、快速服务、不同写入时长、网关倍率等阶梯或优惠规则。更新不重算历史。点模型可手动定价或恢复自动。
- 输入区厂商图标使用 @lobehub/icons-static-png 2.13.0，许可见 notices/lobe-icons.txt。布局参考 FlClash，Flutter 组件由本项目独立实现。UI 维护约定见 AGENTS.md。

## 对账

- 抽屉「用量统计」。在顶部筛选栏点日期、供应商或模型即可就地展开。右侧调节图标直接选择请求状态，点「状态码」在原位置切换至 HTTP 状态码列表，左箭头或系统返回回到状态列表。点选已选项可取消，有生效条件时可用「清除筛选」清除这两项。日期菜单可选当天、近 24 小时、近 7 / 14 / 30 天、全部或自定义起止时间，按供应商、模型、请求状态或 HTTP 状态码筛选。日期按设备本地时区计算。点柱形查看区间，点请求行展开明细。右上角复制当前筛选结果，使用制表符分隔，可粘贴至 Excel。复制后数据位于系统剪贴板，请留意隐私。
- 每次模型调用单独记录，含测试连接、手动重试、失败、停止和工具回传。自动重试关闭。出站前先保存进行中状态，下次启动对未完成记录标记中断。记录按本机流水号写入明文 JSON 文件，包含主机信息、时间、应用、供应商、模型、协议、推理强度、用量、费率、首字和总耗时、状态及可获取的 ID。不保存请求正文、密钥或完整响应。AIMux 可能补全缺失的响应标识，优先按网关请求 ID 核对。
- 缓存命中率按有缓存数据的请求累计读取量除以对应总输入计算。新增输入按总输入扣除已报告的缓存读取、写入。总 Tokens 使用返回的总量或输入加输出，不重复计算缓存。速度用输出除以首个可见文本到流结束的秒数估算。未返回的数值显示 —，不按零成本处理。
- 每个模型可填每百万 Tokens 的美元输入、输出、缓存读取和写入单价。缓存费率留空按普通输入价。预估 = (新增输入 × 输入价 + 输出 × 输出价 + 缓存读取 × 读取价 + 缓存写入 × 写入价) / 1000000。兼容接口按总输入包含缓存量计算。优先采用明确的 cost_usd 或 OpenRouter 的 cost。未配置费率且没有成本字段时不计入成本合计。打开统计时，缺少成本的旧记录有输入输出明细才补估，先用记录原单价，再按匹配网关手动价或参考价补齐。缺少缓存读取量时优先按已知新增输入反推，否则按未命中估算，缓存统计仍保留未知。补估金额保存后不再因调价改变。统计仅包括本机记录的请求，不是供应商账单，清空聊天和清空统计相互独立。
- 聊天请求携带本轮输入、最多 16 轮已完成的上下文、系统指令和工具结果。计算器与设备时间工具最多循环 4 轮。应用仅向你设置的网关发送模型请求，网关端保留策略由服务商决定。Android 的 AIMux 使用应用内短时回环适配器采集实际 HTTP 状态和用量、处理推理参数。仅监听 127.0.0.1 随机端口，用一次会话随机凭据验证，真实 API Key 仅在向选定上游发送时附加，不使用额外云端中转。请仅填写可信的服务地址。

## 开发与发布

本地只打包 Android ARM64。Windows 使用 Flutter 3.50.3、Rust stable、JDK 21 或更新版、Android SDK 36、NDK 28.2.13676358、CMake 3.22.1。先配置 ANDROID_HOME、JAVA_HOME 和 PATH，执行以下命令。

```powershell
rustup target add aarch64-linux-android
./build.ps1
dart analyze
flutter test --no-pub
```

本机构建使用 .signing 下的密钥，首次构建自动生成独立签名，不能覆盖不同签名的安装包。Android Studio 打开项目根目录，安装 Flutter 插件，使用 `./debug-android.ps1 -DeviceId <设备ID>` 进行真机调试。

推送 master 自动触发 [发布工作流](.github/workflows/release.yml)。9 个原生架构作业构建 15 个安装包，全部成功后自动发布版本 v语义版本+构建号，并附校验文件。构建号为 100 加上 Actions 运行编号。重新运行同一次任务不会覆盖已公开版本。仓库签名 Secrets 为 ANDROID_KEYSTORE_BASE64 和 ANDROID_KEYSTORE_PASSWORD。派生项目需使用自己的密钥并替换 tool/ci/sign.sh 的预期证书指纹。

Android 使用 AIMux 0.8.1，构建时校验官方二进制摘要。桌面使用 Dart 直连 SSE。各平台使用 Rust 动态库处理计算、Markdown 和代码高亮。向本机模拟网关 `python tool/mock.py` 发送合成输入即可测试，勿在该脚本中使用真实凭据或私密内容。

## 许可

Luma 自有代码使用 MIT。第三方组件分别保留原许可证，见 [notices](notices)、[AIMux](vendor/aimux/LICENSE) 和 [UI UX Pro Max](.agents/skills/ui-ux-pro-max/LICENSE)。视觉交互参考 FlClash，组件独立实现。
