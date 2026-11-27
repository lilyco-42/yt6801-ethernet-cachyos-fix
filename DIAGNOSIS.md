# 现象

CachyOS（Arch 系，内核 `6.18.60-2-cachyos-lts`）上一块 Motorcomm YT6801 有线网卡（`enp1s0`，
PCI `0000:01:00.0`）会**周期性无故掉线**：链路 `link down → link up` 反复切换，
NetworkManager 的 DHCP 反复 45 秒超时，期间 pacman 大包下载中断，表现为「系统更新失败」。

> 记录时间：2026-11-27 · 设备：AMD 平台 + YT6801 千兆网卡 · 驱动：`yt6801 1.0.31`（DKMS）

# 根因（证据链）

## 1. 内核 watchdog 日志（直接证据）

`journalctl -k` 中反复出现同一序列，**近 1 天 8 次**，自启动以来累计 **68 次** `link down`：

```
yt6801 0000:01:00.0 enp1s0: NETDEV WATCHDOG: CPU: 4: transmit queue 0 timed out 5547 ms
yt6801 0000:01:00.0 enp1s0: tx timeout, device restarting
yt6801 0000:01:00.0 enp1s0: 1 Tx hardware queues,
yt6801 0000:01:00.0: enp1s0 now is link down
yt6801 0000:01:00.0: enp1s0 now is link up, mac_speed=1000.
```

`tx timeout → 设备重启 → 链路闪断`是 YT6801 驱动在此平台上的已知行为。

## 2. NetworkManager DHCP 循环（掉线的连带表现）

```
dhcp4 (enp1s0): activation: beginning transaction (timeout in 45 seconds)
device (enp1s0): state change: ip-config -> failed (reason 'ip-config-unavailable')
device (enp1s0): state change: failed -> disconnected
```

链路闪断时 DHCP 租约丢失，45 秒超时后重连；重连成功前网络不可用。

## 3. 关键诱因：PCIe ASPM L1 已启用

```
LnkCap: Port #0, Speed 2.5GT/s, Width x1, ASPM L1, Exit Latency L1 <64us
LnkCtl: ASPM L1 Enabled; RCB 64 bytes, LnkDisable- CommClk+
```

链路只有 **x1 / 2.5GT/s（PCIe 1.0）** 且 **ASPM L1 电源管理开启**。
这是该驱动在部分主板上周期性掉线的常见放大器——链路进入 L1 后唤醒/时钟恢复异常触发 tx timeout。

## 4. 更新失败是同源，不是源/代理问题（已实测排除）

| 检查 | 结果 |
|---|---|
| `sudo pacman -Syy` | ✅ 全部仓库数据库同步成功 |
| 单包下载 `sudo pacman -S --downloadonly zstd` | ✅ 下载、密钥环、完整性校验全通过 |
| 镜像直连 `curl https://fastly.mirror.pkgbuild.com/...core.db` | ✅ HTTP 200 |
| DNS / 透明代理 | `archlinux.org → 198.18.0.x`（clash/daed fake-ip），**实测不影响下载** |

**真正原因**：`/var/cache/pacman/pkg/` 里堆着下载到一半的 `.part` 残留
（`breeze`、`firefox`、`linux-cachyos` 等，时间戳 11-18），394 个待升级包共约 2.7GB，
`ParallelDownloads = 10` 的高并发在反复闪断的链路上必然中断。

# 已落地的修复

| 项 | 做法 | 生效时机 |
|---|---|---|
| 关闭网卡 offload（立即） | `sudo ethtool -K enp1s0 tso off gso off gro off` | 立即 |
| 关闭网卡 offload（永久） | NetworkManager dispatcher 脚本 `scripts/99-yt6801-offload` → `/etc/NetworkManager/dispatcher.d/`，网卡 `up`/`dhcp4-change` 时自动执行 | 每次连接 |
| 关闭 PCIe ASPM | 内核参数 `pcie_aspm=off` 写入 `/etc/default/limine` 与 `/boot/limine.conf` 的全部 4 条 cmdline（本仓 `limine/` 下留有副本） | **重启后** |
| 降低并发、清残留 | `pacman.conf` 的 `ParallelDownloads` 10→5；删除陈旧 `.part` 与卡住的 `db.lck` | 立即 |

> 本系统用 **limine** 引导（不是 systemd-boot）。`limine-entry-tool` 没有「原地 regenerate」
> 子命令，直接改 `/boot/limine.conf` 才会立即改到实际启动项；`/etc/default/limine` 保证后续
> 内核安装/升级时参数不丢失。

# 验证

```bash
# 1. 当前 offload 应为 off
ethtool -k enp1s0 | grep -E 'segmentation-offload|receive-offload'

# 2. 重启后确认 ASPM 参数进入内核
cat /proc/cmdline | grep pcie_aspm

# 3. 观察一段时间是否还有 tx timeout（应为 0 增长）
journalctl -k --since '1 day ago' | grep -c 'tx timeout'

# 4. 完成系统更新（残留已清、并发已降）
sudo pacman -Syu
```

# 回滚

改动前的备份均以 `*.bak-ethfix` 后缀保留在本机：

- `/boot/limine.conf.bak-ethfix`
- `/etc/default/limine.bak-ethfix`
- `/etc/limine-entry-tool.conf.bak-ethfix`
- `/etc/pacman.conf.bak-ethfix`

撤销 dispatcher 脚本：`sudo rm /etc/NetworkManager/dispatcher.d/99-yt6801-offload`。

# 若重启后仍掉线

1. 换 `yt6801` DKMS 驱动版本（越新越可能修复 tx timeout 路径）。
2. 尝试换 PCIe 插槽 / 网线 / 关闭主板 PCIe ASPM 的 BIOS 选项。
3. 用 `scripts/diag.sh` 重新采样，确认是否仍有 tx timeout 与 ASPM L1。
