#!/bin/sh
# 只读体检：yt6801 掉线根因与当前修复状态
# 用法：sh diag.sh [网卡名，默认 enp1s0]
IFACE="${1:-enp1s0}"

echo "=== 1. 网卡驱动 ==="
ethtool -i "$IFACE" 2>/dev/null | grep -E '^(driver|version|firmware-version|bus-info):' || echo "ethtool 不可用或网卡不存在"

echo
echo "=== 2. PCIe ASPM（应为 L1 Enabled=诱因；内核参数 off 后重启才会改变）==="
BUS=$(ethtool -i "$IFACE" 2>/dev/null | awk '/^bus-info:/{print $2}')
if [ -n "$BUS" ] && command -v lspci >/dev/null 2>&1; then
  LNK=$(lspci -vv -s "$BUS" 2>/dev/null | grep -iE 'LnkCap:|LnkCtl:')
  if [ -z "$LNK" ]; then
    LNK=$(sudo -n lspci -vv -s "$BUS" 2>/dev/null | grep -iE 'LnkCap:|LnkCtl:')
  fi
  if [ -n "$LNK" ]; then
    printf '%s\n' "$LNK" | head -2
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
grep -o 'pcie_aspm=[a-z]*' /proc/cmdline || echo "未发现 pcie_aspm 参数（需重启生效）"

echo
echo "=== 5. 近 1 天 tx timeout / link down 次数 ==="
printf 'tx timeout: '
journalctl -k --since '1 day ago' --no-pager 2>/dev/null | grep -c "$IFACE.*tx timeout"
printf 'link down : '
journalctl -k --since '1 day ago' --no-pager 2>/dev/null | grep -c "$IFACE.*link down"

echo
echo "=== 6. NetworkManager DHCP 失败次数（近 1 天）==="
journalctl -u NetworkManager --since '1 day ago' --no-pager 2>/dev/null | grep -c 'ip-config-unavailable'

echo
echo "=== 7. pacman 残留 .part（应为 0）==="
printf 'pacman 残留 .part: '
find /var/cache/pacman/pkg -maxdepth 1 -name '*.part' -type f 2>/dev/null | wc -l

echo
echo "=== 8. dispatcher 脚本是否就位 ==="
if [ -x /etc/NetworkManager/dispatcher.d/99-yt6801-offload ]; then
  echo "已安装且可执行"
else
  echo "未安装"
fi
