# Changelog

Notable changes to RyMac. The release workflow publishes the section of the tagged version as its release notes.

## Unreleased

### Added

- **Tester Tools** window for each tester. **Info** shows the product serial, hardware and firmware versions, MCU unique ID, USB serial and location, and this connection's link counts: measurement frames, protocol messages, checksum errors, malformed reports, and gaps in the firmware's 0–9 report sequence.
- **Offline Records** lists and downloads the tester's own offline records over USB with firmware V2.01, without USB-disk mode, and opens the downloaded `.bin`. The firmware's directory reply holds 5 files and more overflow the tester's memory, so the list is read only after you confirm that the `data` folder holds at most 5 files, hidden files included.
- **eMarker Profiles** reads, backs up, adds, replaces, and restores the up to 5 Simulated eMarker profiles of a V2.01 tester. Every write is read back to confirm it.
- **Tester Appearance** edits the 8 home-page and large-digit colors, the boot image, and the protocol page background on the tester's RKX3 resource disk. It converts any image to 240 × 240 RGB565 in the stock BMP layout, writes only `main/color.txt`, `logo/logo.bmp`, and `main/chpro.bmp`, backs up each original file on the Mac, and reads every write back. **Eject Disk** unmounts both the RKX3 and RKX3IAP disks: the tester ignores an eject from Finder, and macOS mounts the disk again.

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
