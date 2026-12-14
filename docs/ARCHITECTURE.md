# RyMac（RYKEN 原生 macOS 版）：架构方案

状态：草案，2026-12-10。参照实现：`ryken-mac/`（Tauri 移植，保留作对照，不再加功能）。

## 1. 目标与边界

- 用 SwiftUI 重写全部功能：数据记录仪、导入导出、PD/UFCS 协议分析、测试仪固件更新。
- 在原版基础上改进四项：图表性能与交互、Mac 原生体验、菜单栏实时读数、多设备同时连接。
- 文件格式与原 Windows 程序互通（`.rdb/.rpd/.rud` XOR JSON、`.bin`、CSV）。
- 不变的约束（沿用交接文档第 7 节）：
  - 未经用户明确同意不刷写固件。
  - 不提交、不推送、不改系统级配置。
  - 厂商更新地址和公钥不挪用；原生版不做自动更新，除非用户另行决定发布通道。
  - 测试设备时结束要发 `AA 05 01`。
- 不做：RK-X3SE 的 CH375 IAP（缺硬件和抓包，保持“未支持”提示）。
- 不启用 App Sandbox（硬约束）。沙盒内 `NSTemporaryDirectory()` 在容器里，设备锁就无法与 Tauri 版和原程序互斥；写 `/Volumes/RKX3IAP` 和访问厂商 HID 也需要非沙盒。

## 2. 工具链

- Xcode 27.2、Swift 6.4（严格并发）、部署目标 macOS 14。
- 无第三方依赖。HID 用 IOKit，绘图用 SwiftUI `Canvas`，必要时换 Metal。
- 工程结构：
  - `RykenKit/`：本地 Swift Package，放全部非 UI 逻辑，`swift test` 可在命令行跑。P0 和设备探针只需要它。
  - `Ryken.xcodeproj`：手写的最小 Xcode 工程（objectVersion 77，同步文件夹 `Ryken/`、`RykenQuickLook/`，本地包 `RykenKit`），第一次就构建成功，没有用到 SwiftPM 退路。
  - `package.sh`：Release 构建（universal）、验签、DMG，输出到 `build/`。
  - 金样本：`RykenKit/Tests/Fixtures/tauri-export-1012.rdb`（Tauri 版 22:20 实机导出，1012 点）。

## 3. 模块

```
RykenKit
├── RykenProtocol   帧、CRC、命令、握手、0x20/0x30 解析         纯函数
├── RykenDevice     IOKit HID 传输、设备会话、设备锁、多设备管理  actor
├── RykenData       采样存储、累计量、ed、统计、触发停止、LOD   纯数据
├── RykenFiles      .rdb/.rpd/.rud/.bin/CSV 读写               纯函数
├── RykenAnalyzer   PD、UFCS 报文解码，能力与协商汇总            纯函数
├── RykenCapture    后台消费会话事件：记录器、LOD、协议抓包      锁 + 快照
├── RykenChart      视口、刻度、分道、LOD 折线、选区统计        纯函数
└── RykenFirmware   U 盘升级（/Volumes/RKX3IAP）               async
RyMac.app (SwiftUI)
├── 主窗口                    设备侧栏 + 设备详情（实时数据 / PD / UFCS）
├── 设备窗口（可选，每台一个）  同设备详情
├── 文件窗口（DocumentGroup） 打开 .rdb/.rpd/.rud/.bin，离线分析（只读）
├── 固件更新窗口              U 盘模式升级，需勾选风险确认
├── MenuBarExtra              所有设备的 V/A/W 与记录进度
└── Settings                  插入时自动连接、菜单栏显示、读数样式、界面语言
RykenQuickLook.appex          .rdb/.rpd/.rud 空格预览（沙盒）
```

### 3.1 RykenProtocol

从 `ryken-mac/src-tauri/src/{hid,parser}.rs` 移植，规格以 README“设备与协议”一节为准：帧 `[AA, len, cmd, payload, crc_hi, crc_lo]`，CRC 初值 0x11、多项式 0x2507、末尾 +1；0x20 测量帧偏移 3/7/11/13/15/17/19/21。Rust 单元测试逐条转成 Swift 测试。

### 3.2 RykenDevice

- `IOHIDManager` 按 VID `0x2E3C` / PID `0xAF03` 匹配，监听插拔。
- 写报告：64 字节，以 `0xAA` 开头；与 hidapi 一样把第一个字节作为 report ID 传给 `IOHIDDeviceSetReport`。以 `kIOHIDOptionsTypeSeizeDevice` 打开，与 Tauri 版的 hidapi 一致。
- 固件 V2.01 会静默丢弃 ready 之后约 0.5 s 内的 `AA 02`/`AA 03`，所以命令发送后等 accept，300 ms 无应答就重发（最多 5 次）。
- 输入缓冲区在会话存活期间保持有效；设备调度到专用线程的 run loop。
- 先写命令行探针验证传输（握手、读一帧 0x20、`defer` 发 `AA 05 01`），通过后再写其余模块。
- 每台设备一个 `DeviceSession`（actor）：打开、取 `flock` 锁（`ryken_device_lock_<USB 序列号>.lock`，与原程序同名）、握手、ready、每秒心跳、采样开关、协议监听、关闭时发 `AA 05 01`。
- 输入报告在专用线程的 run loop 上回调，解析后推入会话的采样流，不经过主线程。
- `DeviceManager`（App 内）按 `TesterMonitor` 的插拔快照维护多台设备；每台的 `CaptureEngine` 在后台消费事件，UI 每 40 ms 取一次快照，图表在锁内只读可见区的 LOD 桶。
- 上位机在连接时启动设备采样，并从第一帧维护独立的实时曲线和电压、电流、功率的平均值。录制只截取开始到停止之间的帧，使用用户选择的采样间隔。

### 3.3 RykenData

- 列式存储：每个通道一个 `ContiguousArray<Float>`，时间戳单独一列；温度用哨兵值存储、对外暴露为可选值。
- 累计：容量 Ah、能量 Wh、ed 公式与 `sample.rs::energy_distribution` 一致。
- 抽点：按采样间隔（10/20/100/200/1000 ms）把设备原始上报合成记录点。
  - 实测（`rkprobe`，2026-12-10 22:40）：设备收到 `AA 02 [1, interval]` 后回 `accept`，但无论间隔是 10、20、100、200 还是 1000 ms，0x20 帧都是约 125 帧/s（8 ms 一帧）。ready 后、发 `AA 02` 前 0.5 s 内收到 128 帧（约 256 帧/s）。采样间隔只在主机侧生效。
  - Tauri 版的规则是“距上次入库 ≥ 间隔才入库”。8 ms 帧对 10 ms 间隔只能每隔一帧入库，所以 100 SPS 实际只有 62.5 点/s，这就是 GUI 实测 1012 点/16 s 的原因。
  - 原生版决定：按固定时间格分箱。第 k 个记录点覆盖 `[t0 + k·间隔, t0 + (k+1)·间隔)`，取箱内所有帧的平均值（电压、电流、功率、D±、CC），温度与手机电量取箱内最后一帧；没有帧的箱不产生点。这样 100 SPS 平均正好 100 点/s，且每点不丢数据。
  - 容量 Ah、能量 Wh 用全部 125 帧/s 积分，不受记录间隔影响（Tauri 版用入库点积分）。
- 缓冲：超过缓存深度时降采样保留全时间跨度（改进点，原版丢弃最旧一半）。
- LOD：为每通道维护 min/max 金字塔（每级 2 倍合并），绘图按像素宽度取一层，百万点也只画约 2×宽度个点。
- 触发停止：阈值与持续时间判断在后端（`set_auto_stop_params`，`ryken-mac/src-tauri/src/reader.rs`），从那里移植；前端 `DataView` 只提供设置界面。

### 3.4 RykenFiles

从 `importer.rs` 移植：XOR 0x55 + JSON、原字段名与顺序、`.bin` 4 字节记录与文件名中的 MS/SEC 间隔、CSV 列。用 Tauri 版导出的真实文件（本次实测 1012 点样本）做回归夹具。

### 3.5 RykenAnalyzer

- PD 解码移植自前端 `work/js/app.pretty.js` 55588–56535（消息类型表、PDO/RDO、EPR、VDM）。
- UFCS 解码移植自 112185–112587。
- 差分测试：先确认解码函数是纯函数（不用 `this`、不依赖 Vue 状态）；只把这些函数抽到临时目录，不加载整个前端包（含网络和更新代码）。用 `bun` 运行抽出的函数，对同一批报文生成期望输出（JSON），Swift 解码结果必须逐字段一致。报文样本先用规范构造，真实 0x30 帧抓到后补充（交接 3.6）。

### 3.6 RykenFirmware

移植 U 盘升级流程，并补齐原程序状态码（`FIND_DRIVER`、`RETRYING`、`WAIT_TIMEOUT`、`COPY_FAILED` 等）。只做卷检测与只读检查的测试；真实写入必须先得到用户同意。

`DeviceResources.swift` 管理 RKX3 资源盘：只允许写 `main/color.txt`、`logo/logo.bmp`、`main/chpro.bmp`。`color.txt` 只替换每个键后的 6 位十六进制，其余字节不变；BMP 按原厂布局编码（70 字节头、BI_BITFIELDS 565、小端、自下而上），原厂文件解码再编码逐字节一致。写入先备份原文件，写临时 8.3 文件名、`F_FULLFSYNC`、改名覆盖，再读回比对。测试仪不响应推出（eject）命令，推出后会立刻重新提供介质，macOS 随即重新装载；所以「推出资源盘」只卸载（unmount）同一 USB 位置上的全部卷（RKX3 和 RKX3IAP），不发推出。

### 3.7 V2.01 隐藏命令

依据 `RKX3_V2.01.bin` 的 HID 处理函数 `0x08059DEC`，固件识别的主机命令只有：`00/01` 握手、`02` 采样、`03` 协议监听、`04` 进升级模式（写内部 Flash `0x08007800`）、`05` 断开、`06` 心跳、`08` 从资源盘刷写 `RKX3.bin`、`09` 离线目录、`0A` 读文件、`0B` 续传、`FF` ready，以及 `A5 A5` 模拟 eMarker 档案（`01` 读、`02` 写）和以 `0x55` 开头的数据通道。没有亮度、休眠、校准等设置命令。

- `09`：PD_task 在栈上拼回复，每项 8 字节短文件名前缀和 16 位点数（文件大小 / 4，超过 65,535 截断）。超过 5 项时回复超过 64 字节；栈上缓冲区按 6 项分配，更多项会越界写栈。`f_readdir` 只跳过 `.`、`..`、已删除项、长文件名项和卷标，隐藏文件（如 macOS 留下的 `.DS_Store`、`._*`）也占位。上位机无法预先知道数量，界面要求用户先确认 `data` 文件夹的文件数。
- `0A`/`0B`：按前 6 字节匹配文件名，56 字节一块；满块后等 `0B`，最后一块可以是满块。传输占住 PD_task，读数暂停；中途放弃会让 PD_task 一直等待，所以下载开始后总是读完。
- `A5 A5 02`：未满 5 组时忽略槽号直接追加；满 5 组时按槽号覆盖，固件不检查槽号范围，上位机限制为 1–5。写入后调用 `0x08023B78` 把整块设置写入 SPI Flash。
- `04`、`08` 会改写内部 Flash 或触发刷写，RyMac 只在固件更新窗口用 `04`，不发 `08`。

## 4. 界面与改进点

| 改进 | 做法 |
|---|---|
| 图表性能 | Canvas + LOD；目标：100 SPS 连续 1 小时（36 万点 × 9 通道）滚动与缩放保持 60 fps |
| 图表交互 | 触控板缩放/平移、框选区间统计（均值/最大/最小/积分）、A/B 游标差值、通道显隐与独立 Y 轴 |
| Mac 原生 | 标准菜单与快捷键；`.rdb/.rpd/.rud` 注册 UTType，双击打开；Quick Look 预览；深色/浅色模式；状态恢复 |
| 菜单栏读数 | `MenuBarExtra` 显示每台在线设备的 V/A/W，可点开设备窗口 |
| 多设备 | 每台设备独立窗口、独立锁、独立记录；菜单栏汇总 |

中文为默认界面，英文用 String Catalog，文案取自原前端 i18n（`work/js/app.pretty.js` 115732–117862）。

## 5. 分阶段交付与验证门槛

| 阶段 | 内容 | 通过条件 |
|---|---|---|
| P0a | RykenProtocol + IOKit 设备探针 | `swift test` 通过；实机握手、读到 0x20 帧、退出发 `AA 05 01`；测得原始上报速率 |
| P0b | RykenKit：Files、Data、Analyzer | `swift test` 全过；Files 能读金样本；Analyzer 与 JS 差分一致 |
| P1 | Device + 设备窗口实时读数 + 菜单栏 | 实机：握手、读数与 Tauri 版一致；两实例/多窗口锁正确；退出发 `AA 05 01` |
| P2 | 图表引擎与交互 | 合成 36 万点数据下帧时间测量达标 |
| P3 | 文档窗口、导入导出、CSV、Quick Look | 与 Tauri 版互相导入；Finder 双击与空格预览可用 |
| P4 | PD/UFCS 协议页 | 差分测试通过；有 PD 充电头时实机抓帧 |
| P5 | 固件更新 | 卷检测与状态流转单元测试；真实刷写需用户同意 |
| P6 | 打包 | ad-hoc 签名 App 与 DMG；公证需 Developer ID，另议 |

## 6. 仍依赖外部条件的事项

- 原 Windows 程序导出的 `.rdb/.rpd` 样本（互通的最终确认）。
- UFCS 真实 0x30 帧（需要 UFCS 充电头）。PD 实机抓包已在 2026-12-11 完成（100 W PD 3.0 + PPS 充电头）。
- 统计口径 `elapsed_time` 与原程序是否一致（需 Windows 版对照）。
- RK-X3SE IAP（需硬件与抓包）。
- 公证与分发（需 Developer ID）。
