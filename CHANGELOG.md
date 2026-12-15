# Changelog

Notable changes to RyMac. The release workflow publishes the section of the tagged version as its release notes.

## 1.0.6

### Added

- Switch between the connection chart and the current or last recording. Each keeps its own statistics. Reset the connection chart without interrupting a recording or protocol capture.
- Click **MAX** to locate the highest chart point. Use the waveform button to find instantaneous peaks and see the voltage, current, and power measured in the same frame.

### Changed

- **AVG** now weights each reading by the time since the previous frame. As with charge and energy, each gap counts for at most 2 seconds. **NOW** always shows the latest reading.

### Removed

- The Finder Quick Look extension. Open `.rdb`, `.rpd`, and `.rud` files in RyMac to view recordings and protocol captures.

### Fixed

- Fixed crashes when importing out-of-range intervals, temperatures, or times and when drawing extreme time labels. In `.rdb` files, invalid intervals default to 200 ms and unreadable times fall back to the point index times the interval. Negative temperatures become zero and values of 65535 or higher count as missing. A `.bin` filename that specifies an interval longer than one day defaults to 1 second.
- The frame rate resets after a stall. PD and UFCS captures exclude messages queued before capture started.

### 中文

- 可在「本次连接」和当前或上次录制之间切换，各自保留曲线和统计。重置连接曲线不会中断录制或协议抓包。
- 点 **MAX** 定位曲线最高点。点波形按钮查看并定位瞬时峰值，同时查看该帧的电压、电流和功率。
- **AVG** 改为按相邻测量帧的时间间隔加权。与电量和能量的计算一致，每次中断最多计入 2 秒。**NOW** 始终显示最新读数。
- 移除访达快速查看扩展。请在 RyMac 中打开 `.rdb`、`.rpd` 和 `.rud` 文件，查看测量记录和协议报文。
- 修复导入异常采样间隔、温度或时间，以及绘制极端时间刻度时的闪退。`.rdb` 中无效的采样间隔按 200 毫秒处理，无法读取的时间按采样点序号乘以间隔计算。负温度按零处理，65535 及以上视为缺失。`.bin` 文件名中超过 1 天的间隔按 1 秒处理。
- 数据流中断后重新计算帧率。PD 和 UFCS 抓包会排除开始前已排队的报文。

## 1.0.5

### Removed

- The menu bar readout and its **Show live readings in the menu bar** setting. On macOS 27.3 (26C5047e), drawing the readout made CoreText throw an exception within minutes, and RyMac quit. Close the window to keep a session running, and click the Dock icon to open it again.

### Fixed

- A measurement frame with a NaN or infinite voltage, current, or power is dropped. Before, one such frame made the Ah and Wh totals NaN for the rest of the connection.

### 中文

- 移除菜单栏读数和「在菜单栏显示实时读数」设置。在 macOS 27.3（26C5047e）上，绘制菜单栏读数会使 CoreText 抛出异常，RyMac 几分钟内就会闪退。关闭窗口后会话继续运行，点 Dock 图标可重新打开窗口。
- 修复：电压、电流或功率为 NaN 或无穷大的测量帧会被丢弃。此前一帧这样的数据会使本次连接剩余时间的 Ah、Wh 统计都变成 NaN。

## 1.0.4

### Added

- **Tester Tools** window for each tester. **Info** shows the product serial, hardware and firmware versions, MCU unique ID, USB serial and location, and this connection's link counts: measurement frames, protocol messages, checksum errors, malformed reports, and gaps in the firmware's 0–9 report sequence.
- **Offline Records** lists and downloads the tester's own offline records over USB with firmware V2.01, without USB-disk mode, and opens the downloaded `.bin`. The firmware's directory reply holds 5 files and more overflow the tester's memory, so the list is read only after you confirm that the `data` folder holds at most 5 files, hidden files included.
- **eMarker Profiles** reads, backs up, adds, replaces, and restores the up to 5 Simulated eMarker profiles of a V2.01 tester. Every write is read back to confirm it.
- **Tester Appearance** edits the 8 home-page and large-digit colors, the boot image, and the protocol page background on the tester's RKX3 resource disk. It converts any image to 240 × 240 RGB565 in the stock BMP layout, writes only `main/color.txt`, `logo/logo.bmp`, and `main/chpro.bmp`, backs up each original file on the Mac, and reads every write back. **Eject Disk** unmounts both the RKX3 and RKX3IAP disks: the tester ignores an eject from Finder, and macOS mounts the disk again.
- An info button beside the energy value in live and saved recordings estimates the battery capacity in mAh from the measured Wh, a battery voltage, and a conversion efficiency (3.8 V and 90 % by default).
- **Chart Presets** in live and saved charts selects the RK-X3 channel combinations: voltage, current and power; power; current and power; voltage and current; voltage and power.
- The protocol summary shows the requested watts of the current PD contract and of the UFCS request.

### Changed

- Range statistics read each stored column once, so selections on long recordings update faster.

### Fixed

- The PD summary reports EPR source capabilities only after every chunk arrives. A capture that starts in the middle of a transfer no longer shifts the PDO positions, and a soft reset discards a partial transfer.
- A break in readings restarts the auto-stop timer, so low readings before and after the break no longer count as one run.
- Live Ah and Wh totals include the frames after the last recorded point.

Tester Tools and Tester Appearance were checked on an RK-X3 with firmware V2.01. The firmware update path is still not verified on hardware.

### 中文

- 新增「设备工具」窗口：「信息」显示序列号、硬件和固件版本、MCU 唯一 ID、USB 位置和本次连接的链路统计；「离线记录」在 V2.01 固件上不进 U 盘模式即可列出并下载机身离线记录（固件目录回复只容纳 5 个文件，隐藏文件也计入，读取前须确认文件数）；「eMarker 档案」读取、备份、追加、覆盖和恢复最多 5 组模拟 eMarker 档案，每次写入都读回确认。
- 新增「机身外观」窗口：在 RKX3 资源盘上修改 8 项配色、开机图片和协议页背景，任意图片转换为原厂格式的 240×240 RGB565 BMP；只写 `main/color.txt`、`logo/logo.bmp`、`main/chpro.bmp`，写前备份原文件并读回校验。「推出资源盘」同时卸载 RKX3 和 RKX3IAP 盘，因为测试仪不响应访达的推出命令。
- 新增：实时和已保存记录的能量旁有信息按钮，可按电池电压和转换效率估算电池容量（mAh）；图表新增「曲线组合」菜单，提供 RK-X3 的通道组合；协议摘要显示当前 PD 合约和 UFCS 请求的请求功率。
- 变更：区间统计每列只查找一次，长记录上的选区更新更快。
- 修复：EPR 源能力在所有分块到齐后才显示，抓包从传输中途开始时 PDO 位置不再错位，软复位会丢弃未完成的分块；读数中断后自动停止计时重新开始；实时 Ah、Wh 统计包含最后一个记录点之后的帧。
- 设备工具和机身外观已在 V2.01 固件的 RK-X3 上验证。固件更新流程仍未在实机上验证。

## 1.0.3

### Added

- The Live chart shows the whole connection from the first reading. You no longer need to record to see a curve, and starting or stopping a recording does not clear it.
- A MAX, AVG, and NOW summary of voltage, current, and power for the current connection appears below both readout styles.

### Changed

- Sampling starts when the tester connects. A recording now only sets its own sample rate and the span that you can export.
- The live chart uses 10 samples per second. Exported recordings keep the sample rate that you select.

### Fixed

- Firmware update writes only to the upgrade disk of the selected tester. It matches the disk by USB port, stops when more than one upgrade disk is present or the disk changes, and writes nothing without `Ready.TXT`. It deletes old `.bin` files and then writes `RKX3.bin`, as the original program does.
- Manual firmware update waits up to 30 seconds for the upgrade disk. When the selected tester goes offline, the window switches to manual mode, so a retry uses the mounted disk.
- Long recordings keep their point times in order after the recorder lowers its resolution.
- `.rdb` files with wall-clock times import correctly across the end of daylight saving time.
- In long protocol captures, rows keep their numbers when the oldest messages are dropped. A selection on a dropped row is cleared.

The firmware update path is still not verified on hardware.

### 中文

- 新增：实时页的曲线从连接后的第一帧开始显示，不必开始记录。两种读数样式下方都显示本次连接的电压、电流、功率的最大值、平均值和实时值。
- 变更：连接后立即开始采样。记录只决定导出数据的采样率和时间范围。实时曲线为每秒 10 点。
- 修复：固件更新只写入所选测试仪的升级盘（按 USB 端口匹配）；有多个升级盘、升级盘被替换或缺少 `Ready.TXT` 时不写入；先删除旧 `.bin` 再写入 `RKX3.bin`，与原程序一致。手动模式最多等待 30 秒挂载；所选测试仪离线后自动切换到手动模式。长时间记录降低精度后时间顺序不再错乱。夏令时结束前后的 `.rdb` 墙钟时间可正确导入。长时间协议抓包丢弃旧报文后行号保持不变。
- 固件更新流程仍未在实机上验证。

## 1.0.2 and earlier

See the [GitHub releases](https://github.com/dsh1376/rymac/releases).
