#!/bin/sh
# MSS 钳制：PPPoE WAN（MTU 1492）必备
# 症状：TCP 连接很快但 TLS 握手 5-13 秒、上传卡住
# 用法：sh mss-clamp.sh [接口名]，不带参数时自动找 pppoe 接口

IFACE="${1:-$(ip -o link show 2>/dev/null | awk -F': ' '/pppoe/{print $2; exit}')}"

if [ -z "$IFACE" ]; then
  echo "[SKIP] 没有找到 PPPoE 接口，本次无需钳制"
  exit 0
fi

MTU=$(cat "/sys/class/net/$IFACE/mtu" 2>/dev/null)
echo "[INFO] 接口 $IFACE，MTU ${MTU:-未知}"

for dir in "-o" "-i"; do
  iptables -t mangle -C FORWARD "$dir" "$IFACE" -p tcp --tcp-flags SYN,RST SYN \
    -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null \
  || iptables -t mangle -A FORWARD "$dir" "$IFACE" -p tcp --tcp-flags SYN,RST SYN \
    -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null
done

if iptables -t mangle -C FORWARD -o "$IFACE" -p tcp --tcp-flags SYN,RST SYN \
     -j TCPMSS --clamp-mss-to-pmtu 2>/dev/null; then
  echo "[OK] 已钳制转发流量（$IFACE 双向）"
else
  echo "[FAIL] 转发规则钳制失败，请确认 iptables 可用"
  exit 1
fi

# 代理内核（mihomo / clash）出站是本地发起，走 OUTPUT 而不是 FORWARD，
# 漏掉这一条会让走代理的流量继续翻车：握手能通，传大包时丢、速度忽快忽慢。
if nft list chain ip mangle OUTPUT 2>/dev/null | grep -q maxseg; then
  echo "[OK] 本地出站已钳制"
elif nft add rule ip mangle OUTPUT tcp flags \& \(syn\|rst\) == syn \
       tcp option maxseg size set rt mtu 2>/dev/null; then
  echo "[OK] 已补上本地出站钳制（OUTPUT）"
else
  echo "[WARN] 本地出站钳制失败，走代理的流量可能仍然不稳"
fi
