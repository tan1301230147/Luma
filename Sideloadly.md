# 用 Sideloadly 安装 Luma

适用于 iOS / iPadOS 15 及以上真机。请准备 Windows 或 Mac、数据线、自己的 Apple 账户。未签名 IPA 需要在电脑上签名后安装，直接在手机上点开文件无法安装。

## 首次安装

1. 在本次 GitHub Release 的 iOS 行下载以 `-iOS-arm64-unsigned.ipa` 结尾的文件。不要解压。用 Windows PowerShell 的 `Get-FileHash -Algorithm SHA256 .\文件名.ipa` 或 macOS 终端的 `shasum -a 256 文件名.ipa` 核对同一版本的 `SHA256SUMS.txt`。摘要不一致时停止安装。
2. 从 [Sideloadly 官网](https://sideloadly.io/) 安装电脑端工具。Windows 用户按官网要求准备 iTunes 和 iCloud，使用官网指定的桌面版本。只在自己信任的电脑上操作。
3. 用数据线连接并解锁设备，确认「信任此电脑」。打开 Sideloadly，在 **iDevice** 选中自己的设备，将 IPA 拖入窗口。
4. 在 **Apple ID** 填写自己的 Apple 账户，保留默认签名设置，点击 **Start**。按提示完成认证，等待安装完成。无需向 Luma 开发者提供密码、验证码、证书或设备标识。
5. 如果提示开发者不受信任，在「设置 → 通用 → VPN 与设备管理」找到自己的开发者账户并信任。若显示陌生账户，请停止操作。
6. iOS 16 及以上如提示需要开发者模式，在「设置 → 隐私与安全性 → 开发者模式」开启，重启后确认。开启前请阅读系统安全提示。回到主屏幕打开 Luma。

## 续签与升级

[免费个人账户](https://developer.apple.com/help/account/basics/about-your-developer-account)的描述文件通常 7 天到期。到期前连接设备，用相同账户和应用标识再次安装同一 IPA 即可续签。也可按 [Sideloadly 官方说明](https://sideloadly.io/)配置自动刷新，确保电脑运行且能连接设备。

升级时先备份重要数据，再选择新版本的 IPA 覆盖安装。不要先卸载。更换 Apple 账户、修改应用标识或删除应用可能导致原数据无法访问。配置导出仅包含供应商与模型设置，含明文 API Key，请妥善保管，聊天记录需另行保存。

## 常见问题

- **设备不显示**　解锁手机，确认已经信任电脑，检查数据线能否传输数据，并确认电脑能识别设备。
- **到期后打不开**　保留原应用，先尝试重新签名覆盖安装。若提示标识冲突，核对签名账户和应用标识，避免直接删除应用。
- **无法验证应用**　检查设备联网、开发者信任状态、开发者模式以及个人账户可用的签名名额。
