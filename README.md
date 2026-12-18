# Luma

[![Build and publish](https://github.com/tan1301230147/Luma/actions/workflows/release.yml/badge.svg)](https://github.com/tan1301230147/Luma/actions/workflows/release.yml) · [最新版本](https://github.com/tan1301230147/Luma/releases/latest) · [MIT](LICENSE)

Flutter + Rust 实现的个人 AI 客户端，支持 OpenAI 兼容 Chat Completions 和 Responses、流式 Markdown、代码高亮、多供应商与逐次请求费用统计。

## 下载

| 平台 | 安装包 |
| --- | --- |
| Android | [![APK · ARMv8](https://img.shields.io/badge/APK-ARMv8-35865b?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-arm64-v8a.apk) [![APK · ARMv7](https://img.shields.io/badge/APK-ARMv7-35865b?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-armeabi-v7a.apk) [![APK · x64](https://img.shields.io/badge/APK-x64-35865b?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Android-x86_64.apk) |
| Windows | [![Setup · x64](https://img.shields.io/badge/Setup-x64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-setup.exe) [![Portable · x64](https://img.shields.io/badge/Portable-x64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-x64-portable.zip) [![Setup · arm64](https://img.shields.io/badge/Setup-arm64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-setup.exe) [![Portable · arm64](https://img.shields.io/badge/Portable-arm64-1478bf?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Windows-arm64-portable.zip) |
| macOS | [![DMG · Apple Silicon](https://img.shields.io/badge/DMG-Apple%20Silicon-434552?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-arm64.dmg) [![DMG · Intel](https://img.shields.io/badge/DMG-Intel-434552?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-macOS-x64.dmg) |
| Linux | [![AppImage · x64](https://img.shields.io/badge/AppImage-x64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.AppImage) [![deb · x64](https://img.shields.io/badge/deb-x64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.deb) [![rpm · x64](https://img.shields.io/badge/rpm-x64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-x64.rpm) [![AppImage · arm64](https://img.shields.io/badge/AppImage-arm64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.AppImage) [![deb · arm64](https://img.shields.io/badge/deb-arm64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.deb) [![rpm · arm64](https://img.shields.io/badge/rpm-arm64-b35a26?style=flat-square)](https://github.com/tan1301230147/Luma/releases/latest/download/Luma-Linux-arm64.rpm) |

[校验下载文件的 SHA-256](https://github.com/tan1301230147/Luma/releases/latest/download/SHA256SUMS.txt) · [全部版本](https://github.com/tan1301230147/Luma/releases)

Android 7.0 及以上，主流手机优先用 ARMv8。Windows 提供安装版和解压运行版，未做 Authenticode 签名。macOS 使用 ad hoc 签名，未经 Apple 公证。Linux 使用 Ubuntu 24.04 构建，需兼容的 glibc、GTK 3 运行环境。AppImage 需赋予执行权限。桌面窗口默认采用 420 × 820 的竖向布局，可拖动边缘调整大小或最大化。

## 配置文件与升级

**1.3.0 起所有平台使用明文 JSON，无需本机密码，不读取 1.2.x 加密数据。升级前请自行保留重要资料，升级后重新配置。** API Key、对话及用量记录保存在本机，任何有权限读取这些文件的人都可以查看，请勿上传、共享或提交真实配置。

参照 [config.example.json](config.example.json) 编辑。Android 在「设置 → 配置文件」导出到选定位置，编辑后再导入。桌面端在同一页面查看路径，编辑后点重新加载或重启应用。Windows 使用 %APPDATA%/Luma，Linux 使用 $XDG_CONFIG_HOME/Luma 或 ~/.config/Luma，macOS 使用应用容器下的 Library/Application Support/Luma。各平台可手动交换配置文件，默认不做云同步。

- `items` 为供应商列表，`index` 从 0 开始。每项的 `url` 是完整 API 基础地址，`key` 是该供应商的密钥。`model` 和新对话使用的 `preferred` 必须在 `models` 中。旧配置缺少 `preferred` 时沿用 `model`。
- `responses` 设为 true 使用 Responses。按模型 ID 在 `levels` 里列出可用档位，在 `reasoning` 里指定其中的默认值。在 `rates` 里设置每百万 Tokens 的输入、输出、缓存读、缓存写美元单价，留空对象使用自动参考价。
- `apiTools` 选择供应商工具，缺省开启 `web_search`，可选 `web_fetch` 和 `code_interpreter`，空数组关闭。仅发送已适配的工具。`tools` 单独控制本地计算器和设备时间。
- 只导入可信来源的配置。检查供应商网址后再使用，聊天上下文会发送到该地址。

## 快速开始

1. 左上角菜单打开抽屉，底部「设置」里切换跟随系统、浅色或深色。外观即时生效并单独保存。
2. 在「设置 → 供应商」编辑已有配置或点「添加供应商」。填入 Base URL、API Key 和可选备注。保留地址的版本路径，例如 https://example.org/v1 。只支持 HTTPS，HTTP 仅供本机回环调试。更换供应商会重置当前表单，返回可放弃未保存的改动。
3. 在同一页添加、删除或编辑模型。点选默认模型后测试连接，点底部「保存配置」。测试连接发送简短请求，不带工具或持续模式，可能产生费用。价格在「设置 → 模型价格」里调整。
4. 点模型旁的调节图标，勾选可用档位并指定默认推理强度。例如只选「中、极高」，聊天就只提供这两档。点输入区供应商图标切换模型，点推理按钮临时调档。新对话恢复所选供应商的默认模型和强度。未知模型可按接口能力手动启用推理参数。
5. 「设置 → 助手」可以编辑系统提示词、选择 API 工具和本地工具。输入区的地球图标切换当前供应商的联网搜索。开关表示允许模型使用搜索，具体调用由服务端和模型决定，可能另行收费。
6. 右上角写作图标新建对话。左侧抽屉按日期显示最近 32 条会话，「聊天历史」可搜索或删除全部本机历史。回答支持标题、列表、任务、引用、行内代码、表格、围栏代码块、复制和离线高亮。图片与外链不自动加载，HTML 不执行。超大文档、未知语言及高复杂度代码会降级为普通文本。语言兼容别名不保证语法完全一致。
7. 流式回复默认跟随最新内容。向上翻阅即暂停跟随，手动滑到底部或点右下角向下箭头恢复。

## 模型协议和工具

新建 OpenAI 配置默认选 Responses。旧配置保留所选协议。普通 Chat Completions 模型需要切换到支持 Responses 的供应商接口才能用内置搜索。

| 供应商 | 适配方式 |
| --- | --- |
| OpenAI、兼容的自定义服务 | Responses 支持联网搜索和代码解释器。Chat 仅搜索专用模型使用 `web_search_options` |
| DeepSeek | Chat 和 Responses 支持思考强度。Flash 使用专用搜索及网页读取工具，启用时暂停本地工具。V4 Pro 的内置搜索使用 Responses |
| OpenRouter | 使用路由服务的搜索、网页读取及 `reasoning.effort` |
| Kimi | Chat 支持 K3 推理强度和 K2 系列思考开关。搜索按需请求同一供应商的 `/tools/search_pro`，按次费用不含在本地 Token 估算中 |
| 通义千问 | Chat 使用 `enable_search`，Responses 可选择联网搜索及网页读取 |
| 硅基流动 | Chat 可对支持的模型设置 `enable_thinking`，未提供通用内置搜索 |

Astra 和 Sol 预设不提供关闭思考的选项，初始强度为中。[GPT-6.3 Astra](https://developers.openai.com/api/docs/models/gpt-6.3-astra) 的固定档位对应 `low / medium / high / xhigh / max`。[持续模式](https://developers.openai.com/api/docs/guides/persistent-reasoning) 仅用于支持该功能的 Responses 接口，启用服务端时钟和 24 小时期限，省略固定强度。需要保持连接，可能产生较高费用，关闭应用或网络中断后不会自动恢复。

## 外观、模型和价格

- 左上角打开抽屉，底部设置按通用设置、模型与服务、应用信息分组。主题外观提供实时预览、明暗模式、纯黑背景、6 种主题色、字号与浮动输入栏。关于 Luma 介绍应用、数据和技术。
- 抽屉底部可前往 GitHub 给项目点 Star。「关于 Luma」提供项目、作者、问题反馈和最新版本链接，打不开时可复制地址。启动不请求 GitHub。
- 模型价格内置 CC Switch 253 条公开基础费率。点同步图标更新，优先使用 HTTPS 加速前缀 https://gh-proxy.com/ 拼接 https://raw.githubusercontent.com/farion1231/cc-switch/main/src-tauri/src/database/schema.rs 。可更换可信的下载加速地址。加速失败依次尝试原始文件和 GitHub API，均失败保留上次可用价格。同步仅发送公开文件请求，第三方加速服务可以看到连接 IP，并可能缓存或改变数据。只解析价格表，不执行下载的代码。
- 参考表取自 https://github.com/farion1231/cc-switch/blob/4b713236095d02b0fa9c9183bb52c5a0f4b931e1/src-tauri/src/database/schema.rs 中的 pricing_data。价格匹配模型 ID 或带供应商前缀的末段。表内为基础费率，不包含长上下文、快速服务、不同写入时长、供应商倍率等阶梯或优惠规则。更新不重算历史。点模型可手动定价或恢复自动。
- 输入区厂商图标使用 @lobehub/icons-static-png 2.13.0，许可见 notices/lobe-icons.txt。布局参考 FlClash，Flutter 组件由本项目独立实现。UI 维护约定见 AGENTS.md。

## 对账

- 抽屉「用量统计」。在顶部筛选栏点日期、供应商或模型即可就地展开。右侧调节图标直接选择请求状态，点「状态码」在原位置切换至 HTTP 状态码列表，左箭头或系统返回回到状态列表。点选已选项可取消，有生效条件时可用「清除筛选」清除这两项。日期菜单可选当天、近 24 小时、近 7 / 14 / 30 天、全部或自定义起止时间，按供应商、模型、请求状态或 HTTP 状态码筛选。日期按设备本地时区计算。点柱形查看区间，点请求行展开明细。右上角复制当前筛选结果，使用制表符分隔，可粘贴至 Excel。复制后数据位于系统剪贴板，请留意隐私。
- 每次模型调用单独记录，含测试连接、手动重试、失败、停止和工具回传。自动重试关闭。出站前先保存进行中状态，下次启动对未完成记录标记中断。记录按本机流水号写入明文 JSON 文件，包含主机信息、时间、应用、供应商、模型、协议、推理强度、用量、费率、首字和总耗时、状态及可获取的 ID。不保存请求正文、密钥或完整响应。AIMux 可能补全缺失的响应标识，优先按供应商请求 ID 核对。
- 缓存命中率按有缓存数据的请求累计读取量除以对应总输入计算。新增输入按总输入扣除已报告的缓存读取、写入。总 Tokens 使用返回的总量或输入加输出，不重复计算缓存。速度用输出除以首个可见文本到流结束的秒数估算。未返回的数值显示 —，不按零成本处理。
- 每个模型可填每百万 Tokens 的美元输入、输出、缓存读取和写入单价。缓存费率留空按普通输入价。预估 = (新增输入 × 输入价 + 输出 × 输出价 + 缓存读取 × 读取价 + 缓存写入 × 写入价) / 1000000。兼容接口按总输入包含缓存量计算。优先采用明确的 cost_usd 或 OpenRouter 的 cost。未配置费率且没有成本字段时不计入成本合计。打开统计时，缺少成本的旧记录有输入输出明细才补估，先用记录原单价，再按匹配供应商手动价或参考价补齐。缺少缓存读取量时优先按已知新增输入反推，否则按未命中估算，缓存统计仍保留未知。补估金额保存后不再因调价改变。统计仅包括本机记录的请求，不是供应商账单，清空聊天和清空统计相互独立。
- 聊天请求携带本轮输入、最多 16 轮已完成的上下文、系统指令和工具结果。计算器与设备时间工具最多循环 4 轮。应用仅向你设置的供应商发送模型请求，数据保留策略由供应商决定。Android 优先复用 AIMux。需要完整保留续调字段的请求使用 Dart 直连。AIMux 使用应用内短时回环适配器采集实际 HTTP 状态和用量、处理推理参数。仅监听 127.0.0.1 随机端口，用一次会话随机凭据验证，真实 API Key 仅在向选定上游发送时附加，不使用额外云端中转。请仅填写可信的服务地址。

## 开发与发布

本地只打包 Android ARM64。Windows 使用 Flutter 3.50.3、Rust stable、JDK 21 或更新版、Android SDK 36、NDK 28.2.13676358、CMake 3.22.1。先配置 ANDROID_HOME、JAVA_HOME 和 PATH，执行以下命令。

```powershell
rustup target add aarch64-linux-android
./build.ps1
cargo build --locked --manifest-path core/Cargo.toml
cargo test --locked --manifest-path core/Cargo.toml
dart analyze
flutter test --no-pub --run-skipped
python -m unittest discover -s tool/ci -p "test_*.py"
```

本机构建使用 .signing 下的密钥，首次构建自动生成独立签名，不能覆盖不同签名的安装包。Android Studio 打开项目根目录，安装 Flutter 插件，使用 `./debug-android.ps1 -DeviceId <设备ID>` 进行真机调试。

[工作流](.github/workflows/release.yml) 先根据 [Git 差异规则](tool/ci/impact.py) 生成检查矩阵。普通分支与 PR 按影响运行，只读检查。重命名和删除也参与分析，缺少基准或无法归类时全检，分析出错则停止。正式仓库 master 与上次成功发布比较，只有文档变化时仅检查文档。

有待发布变更时，文档、CI 脚本、Rust、Flutter 四项检查必须全部通过。失败、取消或缺少结果都会阻止发布。随后启动 9 个原生架构作业，任一失败即取消其余作业。发布步骤检查 15 个包和 SHA-256 清单，逐项核验远端摘要后才公开。构建号为 100 加上 Actions 运行编号，检查任务也占用编号。重新运行同一次任务不会覆盖已公开版本。仓库签名 Secrets 为 ANDROID_KEYSTORE_BASE64 和 ANDROID_KEYSTORE_PASSWORD。派生项目需使用自己的密钥并替换 tool/ci/sign.sh 的预期证书指纹。

Android 使用 AIMux 0.8.1，构建时校验官方二进制摘要。桌面使用 Dart 直连 SSE。各平台使用 Rust 动态库处理计算、Markdown 和代码高亮。向本机模拟供应商 `python tool/mock.py` 发送合成输入即可测试，勿在该脚本中使用真实凭据或私密内容。

## 许可

Luma 自有代码使用 MIT。第三方组件分别保留原许可证，见 [notices](notices)、[AIMux](vendor/aimux/LICENSE) 和 [UI UX Pro Max](.agents/skills/ui-ux-pro-max/LICENSE)。视觉交互参考 FlClash，组件独立实现。
