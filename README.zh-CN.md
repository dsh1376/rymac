<div align="center">
  <img src="Ryken/Assets.xcassets/AppIcon.appiconset/icon_256@2x.png" alt="RyMac 图标" width="128" />
  <h1>RyMac</h1>
  <p><b>RYKEN RK-X3 USB-C 功率计（电流表、测试仪）的原生 macOS 上位机：实时电压、电流、功率读数，录制曲线，USB PD（PPS、AVS、EPR）和 UFCS 快充协议抓包。</b></p>
  <p><a href="README.md">English</a> · 简体中文</p>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/SwiftUI-native-0A84FF?style=flat-square" alt="SwiftUI" />
  <img src="https://img.shields.io/badge/Apple_silicon_%2B_Intel-universal-555555?style=flat-square" alt="通用二进制" />
  <img src="https://img.shields.io/badge/i18n-English_%C2%B7_%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-2EA44F?style=flat-square" alt="英文与简体中文" />
  <p>
    <a href="../../releases"><b>下载</b></a> ·
    <a href="docs/USER-GUIDE.zh-CN.md"><b>用户说明书</b></a> ·
    <a href="CONTRIBUTING.md"><b>参与贡献</b></a> ·
    <a href="SECURITY.md"><b>安全</b></a>
  </p>
</div>

<p align="center">
  <img src="docs/images/live.png" alt="RyMac 录制一段 20 V USB-C PD 充电过程" width="900" />
</p>

> 截图为英文界面。系统首选语言为中文时，应用显示中文。

## 功能

- **实时读数**：电压、电流、功率的瞬时值和平均值，以及 D+、D−、CC1、CC2、温度和设备上报的手机电量
- **录制与图表**：每秒 1 到 100 个采样点，可平移缩放、查看区间统计，提供 RK-X3 曲线组合，电流或功率过低时可自动停止，并可按累计能量估算电池容量
- **协议抓包**：解析 USB Power Delivery（PD）和融合快充标准（UFCS）报文，可筛选并查看每个字段。侧边面板列出充电器的供电档位（PDO）、由此可知的协议（PD 3.0、PPS、AVS、EPR）和当前请求及其请求功率
- **文件**：打开和保存与原 Windows 程序互通的 `.rdb`、`.rpd`、`.rud`，导入测试仪原始记录 `.bin`，导出 CSV
- **Mac 原生体验**：菜单栏读数，每台测试仪单独一个窗口，访达快速查看预览
- **两种读数样式**：标准和彩色大数字仪表屏。下方并排显示 MAX、AVG、NOW
- **设备工具**：设备身份和 USB 链路统计，通过 USB 下载机身离线记录，备份和编辑模拟 eMarker 档案（RK-X3 固件 V2.01）
- **机身外观**：通过 RKX3 资源盘修改机身的 8 项屏幕配色、开机图片和协议页背景，并备份原文件
- **固件更新**：支持 RK-X3 和 RK-X3Pro 的 U 盘升级模式
- **语言**：简体中文和英文

<table>
  <tr>
    <td align="center" width="50%"><img src="docs/images/readout-standard.png" alt="标准读数样式" width="284" /><br /><sub>标准</sub></td>
    <td align="center" width="50%"><img src="docs/images/readout-meter.png" alt="仪表屏读数样式" width="284" /><br /><sub>仪表屏</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/images/pd-capture.png" alt="PD 抓包与能力面板" width="900" /><br /><sub>PD 抓包与能力面板：支持协议、PDO 档位和设备请求的档位</sub></td>
  </tr>
</table>

## 安装

| 要求 | 说明 |
| --- | --- |
| Mac | macOS 14 或更高版本，Apple 芯片或 Intel 处理器 |
| 测试仪 | 查看实时读数需要通过 USB 数据线连接 RK-X3。打开已保存的文件无需连接测试仪。 |
| 协议抓包 | 能协商 PD 或 UFCS 的充电器和负载，两者都接到测试仪的测量端口 |

1. 从 [Releases](../../releases) 页面下载 DMG，或用 `./package.sh` 自行构建。
2. 打开 DMG，把 **RyMac** 拖入「应用程序」。
3. 应用采用临时签名，未经 Apple 公证，首次打开会被 macOS 拦截。请按住 Control 点按应用，选择「打开」。

同一台测试仪正在被另一个 RyMac 或 RYKEN 程序使用时，请先退出那个程序。

## 快速开始

1. 用测试仪的 PC 数据端口连接 Mac。RyMac 默认自动连接。如果关闭了自动连接，请在设备菜单中点「连接」。
2. 切到「实时」。收到读数后，曲线和平均值自动更新。图表默认显示电压、电流和功率。打开「通道」可添加数据线电压、温度、设备上报的手机电量、累计电量或累计能量。
3. 按 **⌘R** 开始一段可导出的记录，按 **⌘.** 停止。要调整采样率、时间轴或自动停止规则，请打开「记录设置」。
4. 在「上次记录」中选择「导出…」。保存为 `.rdb` 可用 RyMac 重新打开，保存为 CSV 可交给其他工具分析。

录制可选每秒 1、10、50 或 100 个采样点，默认 10 个。开启自动停止后，电流或功率持续低于或等于指定阈值，达到设定的时间，录制就会结束。退出 RyMac 前，请导出要保留的记录和抓包。

在设置或读数右键菜单中，可切换「标准」和「仪表屏」。

## 使用

| 操作 | 用法 |
| --- | --- |
| 查看图表 | 默认显示本次连接的整段曲线。拖动平移，滚轮或捏合缩放，悬停读数。按住 Shift 拖动查看区间统计，双击回到整段曲线。 |
| 跟随实时数据 | 点「跟随最新」，让最新数据保持在视野内。 |
| 选择曲线通道 | 点图例可隐藏该通道。在「通道」菜单中开关通道，或在「曲线组合」中选一组。 |
| 估算电池容量 | 在实时读数或已保存记录中，点累计能量旁的信息按钮，输入电池电压和转换效率。 |
| 切换页面 | **⌘1** 打开「实时」，**⌘2** 打开 PD，**⌘3** 打开 UFCS。 |
| 捕获协议报文 | 在 PD 或 UFCS 页点「开始抓包」。停止后可导出有报文的抓包。可按消息、备注或原始数据筛选，点选一行查看字段。PD 页还可隐藏 GoodCRC。右侧能力面板显示充电器的 PDO 或 UFCS 模式，并标出设备请求的那一档；点面板按钮可隐藏。 |
| 打开已保存的文件 | 按 **⌘O**，选择 `.rdb`、`.rpd`、`.rud` 或测试仪的原始记录 `.bin`。导出的 CSV 可用电子表格或分析工具打开。 |
| 在访达预览 | 选中 `.rdb`、`.rpd` 或 `.rud`，按**空格键**。macOS 需先注册应用内附的快速查看扩展。 |
| 查看测试仪 | 在设备菜单中选「设备工具…」。「信息」显示身份和链路统计，「离线记录」下载机身记录，「eMarker 档案」备份和编辑模拟 eMarker 档案。 |
| 修改机身配色或开机图片 | 选「机身外观…」，再让测试仪进入 U 盘模式：按住返回键插入数据线。写入后推出 RKX3 盘，重新上电生效。 |
| 在菜单栏保留读数 | 在设置中开启「在菜单栏显示实时读数」。关闭主窗口后，会话继续运行。按 **⌘Q** 退出应用并释放测试仪。 |

同一台测试仪一次只能抓取 PD 或 UFCS 其中一种协议。抓包页会显示报文列表，以及各条报文对应的电压和电流。抓包可与测量录制同时进行。

## 语言

界面支持简体中文和英文，默认跟随 macOS 的语言顺序。若只想改 RyMac 的语言，请在 RyMac 设置中选择「语言」，再点「立即重新启动」。这个选项与「系统设置 > 通用 > 语言与地区 > 应用程序」里的设置相同。访达快速查看预览始终跟随 macOS。

文件内容不随语言变化：导出文件中的 CSV 表头、文件名和协议解析字段在两种语言下相同。

## 固件更新

「固件更新…」窗口支持 RK-X3 和 RK-X3Pro 的 U 盘升级模式。自动升级等待所选 USB 端口上新出现的 `RKX3IAP` 卷，手动模式要求只连接一个升级盘。应用确认 `Ready.TXT` 存在后，删除升级盘根目录中的 `.bin` 文件，再写入 `RKX3.bin`。请确认固件与测试仪的具体型号和硬件版本匹配，并保持供电和连接，直至测试仪重启。

> [!WARNING]
> 实际刷写流程尚待实机验证。写入时断电或拔线会让测试仪无法启动。操作风险与恢复方法见[用户说明书](docs/USER-GUIDE.zh-CN.md#7-固件更新)。

## 从源码构建

请使用本项目已验证的 Xcode 27.2，并在仓库根目录执行以下命令。

```sh
# 运行 Swift 包的测试，无需测试仪。
swift test --package-path RykenKit

# 构建用于调试的应用和快速查看扩展。
xcodebuild build -project Ryken.xcodeproj -scheme Ryken \
  -configuration Debug -destination 'platform=macOS'

# 在 build/ 中生成通用 Release 版应用和磁盘映像。
./package.sh

# 运行本地化检查、工作流检查和包测试。
make check
```

界面文字保存在字符串目录（`Localizable.xcstrings`）中，位于 `Ryken/`、`RykenQuickLook/` 和各个 `RykenKit/Sources/*/Resources/` 目录。源语言为简体中文。新增或修改文字后，先在 Xcode 中构建，再在目录中补上英文译文，最后运行 `make localization`。

<details>
<summary><b>目录结构</b></summary>

| 路径 | 内容 |
| --- | --- |
| `Ryken/` | SwiftUI 应用 |
| `RykenQuickLook/` | 访达快速查看扩展 |
| `RykenKit/` | Swift 包：设备会话、录制、图表、文件格式、PD 与 UFCS 解码、固件更新 |
| `RykenKit/Sources/rkprobe/` | 测试仪命令行探测工具 |
| `scripts/` | 仓库检查脚本，例如字符串目录检查 |
| `tools/` | 应用图标生成器，以及解码器测试用的基准文件生成器 |
| `docs/` | [架构文档](docs/ARCHITECTURE.md)、用户说明书和 README 图片 |

</details>

<details>
<summary><b>持续集成与发布</b></summary>

GitHub Actions 运行以下工作流。所有 Action 都按提交 SHA 固定版本，由 Dependabot 保持更新。

| 工作流 | 触发条件 | 内容 |
| --- | --- | --- |
| [CI](.github/workflows/ci.yml) | 推送到 `main`、拉取请求、手动 | 在 `xcode-27` 运行器上运行 RykenKit 测试，构建通用应用和 DMG，检查签名、架构、快速查看扩展和英文资源，并把 DMG 上传为工作流产物。只改文档或仓库设置时跳过。 |
| [Lint](.github/workflows/lint.yml) | 推送到 `main`、拉取请求、手动 | 用 `scripts/check_localization.py` 检查字符串目录，用 actionlint 检查工作流。 |
| [Secrets](.github/workflows/secrets.yml) | 推送到 `main`、拉取请求、手动 | 用 gitleaks 扫描完整历史。 |
| [Release](.github/workflows/release.yml) | 标签 `v*` | 运行检查，构建 DMG，确认标签与应用版本一致，并发布附带 DMG 和 `SHA256SUMS.txt` 的 GitHub Release。发布说明取自 `CHANGELOG.md` 中对应版本的小节。公开仓库还会生成构建来源证明。 |

发布新版本时，先在 Xcode 项目中设置 `MARKETING_VERSION`，在 `CHANGELOG.md` 中添加 `## <版本号>` 小节，再推送对应标签，例如 `git tag v1.0.0 && git push origin v1.0.0`。

</details>

## 参与贡献与安全

开发环境、检查项和本地化流程见 [CONTRIBUTING.md](CONTRIBUTING.md)。AI 代理请遵循 [AGENTS.md](AGENTS.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私下报告。
