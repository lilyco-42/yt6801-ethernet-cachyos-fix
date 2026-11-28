#!/bin/sh
# 只读体检：yt6801 掉线根因与当前修复状态
# 用法：sh diag.sh [网卡名，默认 enp1s0]
IFACE="${1:-enp1s0}"

echo "=== 1. 网卡驱动 ==="
ethtool -i "$IFACE" 2>/dev/null | grep -E '^(driver|version|firmware-version|bus-info):' || echo "ethtool 不可用或网卡不存在"

echo
echo "=== 2. PCIe ASPM（修复后 LnkCtl 应为 ASPM Disabled；只写 pcie_aspm=off 不够）==="
BUS=$(ethtool -i "$IFACE" 2>/dev/null | awk '/^bus-info:/{print $2}')
if [ -n "$BUS" ] && command -v lspci >/dev/null 2>&1; then
  LNK=$(lspci -vv -s "$BUS" 2>/dev/null | grep -iE 'LnkCap:|LnkCtl:')
  if [ -z "$LNK" ]; then
    LNK=$(sudo -n lspci -vv -s "$BUS" 2>/dev/null | grep -iE 'LnkCap:|LnkCtl:')
  fi
  if [ -n "$LNK" ]; then
    printf '%s\n' "$LNK" | head -2
    case "$LNK" in
      *"ASPM L1 Enabled"*) echo "!! ASPM L1 仍启用：sudo setpci -s $BUS 80.w=0140" ;;
      *"ASPM Disabled"*) echo "OK: 链路层 ASPM 已关闭" ;;
    esac
  else
    echo "LnkCap 读取失败：请手动 sudo lspci -vv -s $BUS"
  fi
else
  echo "lspci 不可用"
fi

echo
echo "=== 3. offload 状态（修复后 tso/gso/gro 应为 off）==="
ethtool -k "$IFACE" 2>/dev/null | grep -iE '^(tcp-segmentation-offload|generic-segmentation-offload|generic-receive-offload):'

echo
echo "=== 4. 内核启动参数（重启后应含 pcie_aspm=off）==="
CMD=$(cat /proc/cmdline 2>/dev/null || sudo -n cat /proc/cmdline 2>/dev/null)
if printf '%s\n' "$CMD" | grep -o 'pcie_aspm=[a-z]*'; then
  :
else
  echo "未发现 pcie_aspm 参数（或无权读取 /proc/cmdline）"
fi

echo
echo "=== 5. 近 1 天 tx timeout / link down / IO_PAGE_FAULT 次数 ==="
printf 'tx timeout   : '
journalctl -k --since '1 day ago' --no-pager 2>/dev/null | grep -c "$IFACE.*tx timeout"
printf 'link down    : '
journalctl -k --since '1 day ago' --no-pager 2>/dev/null | grep -c "$IFACE.*link down"
printf 'IO_PAGE_FAULT: '
journalctl -k --since '1 day ago' --no-pager 2>/dev/null | grep -c 'IO_PAGE_FAULT'

echo
echo "=== 6. NetworkManager DHCP 失败次数（近 1 天）==="
journalctl -u NetworkManager --since '1 day ago' --no-pager 2>/dev/null | grep -c 'ip-config-unavailable'

echo
echo "=== 7. pacman 残留 .part（应为 0）==="
printf 'pacman 残留 .part: '
find /var/cache/pacman/pkg -maxdepth 1 -name '*.part' -type f 2>/dev/null | wc -l

echo
echo "=== 8. dispatcher / udev 规则是否就位 ==="
if [ -x /etc/NetworkManager/dispatcher.d/99-yt6801-offload ]; then
  echo "dispatcher: 已安装且可执行"
else
  echo "dispatcher: 未安装"
fi
if [ -f /etc/udev/rules.d/99-yt6801-aspm-off.rules ]; then
  echo "udev ASPM 规则: 已安装"
else
  echo "udev ASPM 规则: 未安装"
fi
