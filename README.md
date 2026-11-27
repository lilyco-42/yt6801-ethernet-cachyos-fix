# YT6801 有线网卡周期性掉线（CachyOS）修复记录

> 一句需求：CachyOS 上 Motorcomm YT6801 有线网卡周期性 `tx timeout → link down`，连带 pacman 大包下载中断，表现为「系统更新失败」。
> 验收：重启后 `pcie_aspm=off` 生效、offload 为 off、`tx timeout` 不再增长、`sudo pacman -Syu` 完成。

## 现象与根因

完整证据链、对照实验和已排除项见 [DIAGNOSIS.md](DIAGNOSIS.md)。摘要：

- 驱动 `yt6801 1.0.31`（DKMS）反复 `NETDEV WATCHDOG: transmit queue 0 timed out` → 设备重启 → link down/up（1 天 8 次 tx timeout / 68 次 link down）。
- 诱因：PCIe x1 / 2.5GT/s 链路启用 **ASPM L1**。
- 「更新失败」同源：掉链打断大包下载，缓存里堆积 `.part` 残留；镜像/DNS/代理实测均正常，已排除。

## 修复清单（本机已落地）

| 改动 | 本机路径 | 本仓副本 | 生效 |
|---|---|---|---|
| 立即关 offload | `ethtool -K enp1s0 tso off gso off gro off` | — | 立即 |
| 永久关 offload | `/etc/NetworkManager/dispatcher.d/99-yt6801-offload` | `scripts/99-yt6801-offload` | 每次连接 |
| 关 PCIe ASPM | `/etc/default/limine` + `/boot/limine.conf` 全部 4 条 cmdline | `limine/` | **重启后** |
| 降低并发 | `/etc/pacman.conf` 的 `ParallelDownloads` 10→5 | `pacman.conf.diff` | 立即 |

改动前备份均以 `*.bak-ethfix` 后缀留在主机对应目录（详见 DIAGNOSIS.md「回滚」）。

## 一键体检（只读）

```bash
sh scripts/diag.sh          # 默认 enp1s0
sh scripts/diag.sh enp1s0   # 指定网卡
```

输出 8 项：驱动、ASPM、offload、内核参数、tx timeout/link down 次数、DHCP 失败、`.part` 残留、dispatcher 是否就位。
脚本只读，不修改系统；`lspci` 需要 root 才能读完整 LnkCap 时会提示手动 sudo。

## 安装（给遇到同样问题的人）

```bash
# 1. 永久关闭 offload
sudo cp scripts/99-yt6801-offload /etc/NetworkManager/dispatcher.d/
sudo chmod 755 /etc/NetworkManager/dispatcher.d/99-yt6801-offload
sudo ethtool -K enp1s0 tso off gso off gro off

# 2. 关闭 PCIe ASPM（按你的引导器改；本机为 limine）
#    在内核 cmdline 末尾加 pcie_aspm=off，然后重启
#    limine: /etc/default/limine 的 KERNEL_CMDLINE[default] 与 /boot/limine.conf

# 3. 降低 pacman 并发、清理残留
sudo sed -i -E 's/^#?ParallelDownloads[[:space:]]*=[[:space:]]*[0-9]+/ParallelDownloads = 5/' /etc/pacman.conf
sudo rm -f /var/cache/pacman/pkg/*.part /var/lib/pacman/db.lck

# 4. 重启后验证
sh scripts/diag.sh
```

## 许可证

MIT — 见 [LICENSE](LICENSE)。
