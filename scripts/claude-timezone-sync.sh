#!/usr/bin/env bash
# claude-timezone-sync.sh —— 按出口 IP 自动校正系统时区，防止「时区与 IP 不一致」
#
# 用法：
#   ./claude-timezone-sync.sh --check     只检查，不一致返回 1
#   ./claude-timezone-sync.sh --dry-run   打印将要设置的值，不做修改
#   ./claude-timezone-sync.sh --apply     写系统时区并关闭「自动设置时区」
#
# 环境变量：
#   EXPECT_TZ   强制期望时区（如 America/Los_Angeles），设置后不再查询出口
#   IPINFO_URL  出口查询地址，默认 https://ipinfo.io/json

set -uo pipefail

EXPECT_TZ="${EXPECT_TZ:-}"
IPINFO_URL="${IPINFO_URL:-https://ipinfo.io/json}"
MODE="${1:---check}"

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

current_tz() {
  local tz=""
  tz="$(readlink /etc/localtime 2>/dev/null | sed 's#.*/zoneinfo/##')"
  if [ -z "$tz" ] && command -v timedatectl >/dev/null 2>&1; then
    tz="$(timedatectl show -p Timezone --value 2>/dev/null)"
  fi
  if [ -z "$tz" ] && command -v systemsetup >/dev/null 2>&1; then
    tz="$(sudo -n systemsetup -gettimezone 2>/dev/null | sed 's/^Time Zone: //')"
  fi
  printf '%s' "$tz"
}

detect_tz() {
  if [ -n "$EXPECT_TZ" ]; then
    printf '%s' "$EXPECT_TZ"
    return 0
  fi

  local json tz
  json="$(curl -fsS --max-time 10 "$IPINFO_URL" 2>/dev/null)" || return 1
  tz="$(printf '%s' "$json" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("timezone",""))' 2>/dev/null)"
  if [ -z "$tz" ] && command -v jq >/dev/null 2>&1; then
    tz="$(printf '%s' "$json" | jq -r '.timezone // empty')"
  fi
  printf '%s' "$tz"
}

apply_macos() {
  local tz="$1"
  sudo systemsetup -settimezone "$tz" >/dev/null 2>&1 || return 1
  # 关闭「按位置自动设置时区」，否则系统会在联网后自行改回去
  sudo defaults write /Library/Preferences/com.apple.timezone.auto Active -bool false 2>/dev/null || true
  sudo killall -HUP SystemUIServer 2>/dev/null || true
}

apply_linux() {
  sudo timedatectl set-timezone "$1" >/dev/null 2>&1
}

has_sudo() { sudo -n true 2>/dev/null; }

CURRENT="$(current_tz)"
DESIRED="$(detect_tz)"

if [ -z "$DESIRED" ]; then
  log "[FAIL] 无法确定期望时区：出口查询失败，可设 EXPECT_TZ 后重试"
  exit 1
fi

log "当前时区=${CURRENT:-未知} 期望时区=${DESIRED}"

case "$MODE" in
  --check)
    if [ "$CURRENT" = "$DESIRED" ]; then
      log "[OK] 时区与出口一致"
      exit 0
    fi
    log "[FAIL] 时区与出口不一致，运行 --apply 修正"
    exit 1
    ;;
  --dry-run)
    log "[DRY-RUN] 将把时区设为 ${DESIRED}，并关闭自动设置时区"
    exit 0
    ;;
  --apply)
    if [ "$CURRENT" = "$DESIRED" ]; then
      log "[OK] 已是目标时区，无需修改"
    else
      if ! has_sudo; then
        log "[FAIL] 需要无密码 sudo：在 /etc/sudoers.d 放行 systemsetup 或 timedatectl"
        exit 1
      fi
      if [ "$(uname -s)" = "Darwin" ]; then
        apply_macos "$DESIRED" || { log "[FAIL] 写入时区失败"; exit 1; }
      else
        apply_linux "$DESIRED" || { log "[FAIL] 写入时区失败"; exit 1; }
      fi
      log "[OK] 时区已改为 $DESIRED"
    fi
    log "提示：浏览器语言仍需人工对齐（Safari 首选语言 English 置顶 / chrome://settings/languages）"
    exit 0
    ;;
  *)
    echo "用法: $0 [--check|--dry-run|--apply]" >&2
    exit 2
    ;;
esac
