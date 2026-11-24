#!/bin/sh
# ai-anchor-gate.sh —— 启动门禁（fail-closed）
# 作用：代理链路任一关键条件不满足时，把 AI 域名解析到 0.0.0.0，宁可不可用，也不回落直连。
# 适用：OpenWrt / ImmortalWrt / iStoreOS + OpenClash（ash）
#
# 用法：
#   ai-anchor-gate.sh --check      只检查并打印，返回 1 表示当前不合格
#   ai-anchor-gate.sh --run        检查并按结果上/下黑洞（cron 调用）
#   ai-anchor-gate.sh --install    写入每 2 分钟的 cron
#   ai-anchor-gate.sh --uninstall  移除 cron 与黑洞
#
# 配置（/etc/ai-anchor-gate.conf）：
#   EXPECT_IP=198.51.100.10      必填，锚定的住宅出口 IP
#   DNS_PORT=7874                可选，OpenClash DNS 端口
#   TUN_IF=utun                  可选，TUN 网卡名

CONF=/etc/ai-anchor-gate.conf
BLOCK_CONF=/etc/dnsmasq.d/ai-anchor-block.conf
DNSMASQ_MAIN=/etc/dnsmasq.conf
CRON_FILE=/etc/crontabs/root
TAG="ai-anchor-gate"
DOMAINS="claude.ai anthropic.com claude.com chatgpt.com openai.com gemini.google.com"

log() { logger -t "$TAG" "$*" 2>/dev/null; printf '%s\n' "$*"; }

load_conf() {
  [ -f "$CONF" ] && . "$CONF"
  EXPECT_IP="${EXPECT_IP:-}"
  DNS_PORT="${DNS_PORT:-7874}"
  TUN_IF="${TUN_IF:-utun}"
}

check_kernel() {
  pgrep -f '/etc/openclash/clash' >/dev/null 2>&1
}

check_tun() {
  ip link show "$TUN_IF" >/dev/null 2>&1
}

check_dns() {
  if command -v ss >/dev/null 2>&1; then
    ss -lnup 2>/dev/null | grep -q ":$DNS_PORT "
  else
    netstat -lnup 2>/dev/null | grep -q ":$DNS_PORT "
  fi
}

check_exit() {
  [ -n "$EXPECT_IP" ] || return 1
  got=$(curl -fsS --max-time 8 https://ipinfo.io/ip 2>/dev/null)
  [ "$got" = "$EXPECT_IP" ]
}

run_checks() {
  fail=0
  check_kernel || { log "[FAIL] OpenClash 内核未运行"; fail=1; }
  check_tun    || { log "[FAIL] TUN 网卡 $TUN_IF 不存在"; fail=1; }
  check_dns    || { log "[FAIL] DNS $DNS_PORT 未监听"; fail=1; }
  check_exit   || { log "[FAIL] 出口不等于 $EXPECT_IP"; fail=1; }
  return $fail
}

ensure_conf_dir() {
  mkdir -p /etc/dnsmasq.d
  grep -q '^conf-dir=/etc/dnsmasq.d' "$DNSMASQ_MAIN" 2>/dev/null || \
    echo 'conf-dir=/etc/dnsmasq.d,*.conf' >> "$DNSMASQ_MAIN"
}

block_on() {
  [ -f "$BLOCK_CONF" ] && return 0
  ensure_conf_dir
  : > "$BLOCK_CONF"
  for d in $DOMAINS; do
    echo "address=/$d/0.0.0.0" >> "$BLOCK_CONF"
    echo "address=/*.$d/0.0.0.0" >> "$BLOCK_CONF"
  done
  /etc/init.d/dnsmasq restart >/dev/null 2>&1
  log "[BLOCK] 关键检查未通过，AI 域名已黑洞"
}

block_off() {
  [ -f "$BLOCK_CONF" ] || return 0
  rm -f "$BLOCK_CONF"
  /etc/init.d/dnsmasq restart >/dev/null 2>&1
  log "[RECOVER] 检查通过，黑洞已解除"
}

case "$1" in
  --check)
    load_conf
    if run_checks; then
      log "[OK] 门禁四项全部通过"
      exit 0
    fi
    exit 1
    ;;
  --run)
    load_conf
    if run_checks; then block_off; else block_on; fi
    ;;
  --install)
    grep -q "$TAG" "$CRON_FILE" 2>/dev/null || \
      echo "*/2 * * * * /usr/bin/ai-anchor-gate.sh --run >/dev/null 2>&1 # $TAG" >> "$CRON_FILE"
    /etc/init.d/cron restart >/dev/null 2>&1
    log "[OK] 已写入 cron（每 2 分钟）"
    ;;
  --uninstall)
    sed -i "/$TAG/d" "$CRON_FILE" 2>/dev/null
    /etc/init.d/cron restart >/dev/null 2>&1
    block_off >/dev/null 2>&1
    log "[OK] 已移除 cron 与黑洞"
    ;;
  *)
    echo "用法: $0 [--check|--run|--install|--uninstall]" >&2
    exit 2
    ;;
esac
