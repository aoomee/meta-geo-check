#!/usr/bin/env bash
# ipv6.sh — 安全、持久化、可一键恢复的 Linux VPS IPv6 开关
# Repo: https://github.com/aoomee/meta-geo-check
#
# 用法：
#   ./ipv6.sh off              # 关闭外网 IPv6（立即生效 + 重启持久）
#   ./ipv6.sh on               # 恢复 IPv6 并清理配置
#   ./ipv6.sh status           # 查看当前状态（默认）
#   ./ipv6.sh off --include-lo # 同时关闭 lo 回环 (::1)
#   ./ipv6.sh off --force      # 跳过 SSH over IPv6 防自锁检查

set -uo pipefail

ACTION=""
INCLUDE_LO=0
FORCE=0
VERBOSE=0
USE_COLOR=1
[[ -t 1 ]] || USE_COLOR=0

SYSCTL_FILE="/etc/sysctl.d/99-disable-ipv6.conf"
SERVICE_NAME="disable-ipv6.service"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}"

usage() {
  cat <<'EOF'
用法: ipv6.sh [off|on|status] [选项]

  off             关闭外网 IPv6（立即生效 + 重启持久）
  on              恢复 IPv6 并清理配置
  status          查看当前状态（默认）

选项:
  --include-lo    同时禁用 lo 回环 IPv6 (::1)
  --force         跳过 SSH over IPv6 防自锁检测
  -v, --verbose   显示详细配置路径与内核参数
  --no-color      关闭彩色输出
  -h, --help      显示帮助
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    off|disable) ACTION="off"; shift ;;
    on|enable)   ACTION="on"; shift ;;
    status)      ACTION="status"; shift ;;
    --include-lo) INCLUDE_LO=1; shift ;;
    --force)      FORCE=1; shift ;;
    -v|--verbose) VERBOSE=1; shift ;;
    --no-color)   USE_COLOR=0; shift ;;
    -h|--help)    usage; exit 0 ;;
    *)
      echo "未知参数: $1 (使用 -h 查看帮助)" >&2
      exit 1 ;;
  esac
done

[[ -z "$ACTION" ]] && ACTION="status"

if [[ "$USE_COLOR" -eq 1 ]]; then
  C_BRED=$'\033[1;31m'
  C_BGREEN=$'\033[1;32m'
  C_BYELLOW=$'\033[1;33m'
  C_BCYAN=$'\033[1;36m'
  C_DIM=$'\033[2m'
  C_BOLD=$'\033[1m'
  C_RST=$'\033[0m'
else
  C_BRED="" C_BGREEN="" C_BYELLOW="" C_BCYAN="" C_DIM="" C_BOLD="" C_RST=""
fi

has_systemd() {
  command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]
}

require_linux_root() {
  if [[ "$(uname -s)" != "Linux" ]]; then
    printf '\n  %s✖ 错误%s  仅支持 Linux VPS\n\n' "$C_BRED" "$C_RST" >&2
    exit 1
  fi
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    printf '\n  %s✖ 权限%s  需要 root 权限，请使用 sudo 运行\n\n' "$C_BRED" "$C_RST" >&2
    exit 1
  fi
}

check_ssh_ipv6_guard() {
  [[ "$FORCE" -eq 1 ]] && return 0
  local client_ip=""
  if [[ -n "${SSH_CONNECTION:-}" ]]; then
    client_ip="${SSH_CONNECTION%% *}"
  elif [[ -n "${SSH_CLIENT:-}" ]]; then
    client_ip="${SSH_CLIENT%% *}"
  fi
  if [[ "$client_ip" == *:* ]]; then
    printf '\n  %s✖ 拦截%s  当前 SSH 通过 IPv6 连接 (%s)\n' "$C_BRED" "$C_RST" "$client_ip"
    printf '  %s        请改用 IPv4 登录，或加 --force 强制执行%s\n\n' "$C_DIM" "$C_RST"
    exit 1
  fi
}

get_global_v6() {
  if command -v ip >/dev/null 2>&1; then
    ip -6 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n 1
  fi
}

do_status() {
  local all_v="未知" def_v="未知" lo_v="未知" g6="" persist="未配置" persist_ok=0
  [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && all_v=$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)
  [[ -r /proc/sys/net/ipv6/conf/default/disable_ipv6 ]] && def_v=$(cat /proc/sys/net/ipv6/conf/default/disable_ipv6)
  [[ -r /proc/sys/net/ipv6/conf/lo/disable_ipv6 ]] && lo_v=$(cat /proc/sys/net/ipv6/conf/lo/disable_ipv6)
  g6=$(get_global_v6)

  if [[ -f "$SYSCTL_FILE" && -f "$SERVICE_FILE" ]]; then
    persist="已配置"; persist_ok=1
    [[ "$VERBOSE" -eq 1 ]] && persist="已配置 (sysctl.d + systemd)"
  elif [[ -f "$SYSCTL_FILE" ]]; then
    persist="已配置"; persist_ok=1
    [[ "$VERBOSE" -eq 1 ]] && persist="已配置 (sysctl.d)"
  fi

  local v_detail=""
  [[ "$VERBOSE" -eq 1 ]] && v_detail="  ${C_DIM}(all=${all_v} default=${def_v} lo=${lo_v})${C_RST}"

  printf '\n'
  printf '  %sIPv6%s  %s状态%s\n' "$C_BOLD" "$C_RST" "$C_DIM" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  if [[ "$all_v" == "1" ]]; then
    printf '  %s内核开关%s   %s✔%s  已关闭%s\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$v_detail"
  elif [[ "$all_v" == "0" ]]; then
    printf '  %s内核开关%s   %s●%s  已开启%s\n' "$C_DIM" "$C_RST" "$C_BYELLOW" "$C_RST" "$v_detail"
  else
    printf '  %s内核开关%s   %s-%s  不可用\n' "$C_DIM" "$C_RST" "$C_DIM" "$C_RST"
  fi
  if [[ -n "$g6" ]]; then
    printf '  %s公网地址%s   %s●%s  %s%s%s\n' "$C_DIM" "$C_RST" "$C_BYELLOW" "$C_RST" "$C_BCYAN" "$g6" "$C_RST"
  else
    printf '  %s公网地址%s   %s-%s  无\n' "$C_DIM" "$C_RST" "$C_DIM" "$C_RST"
  fi
  if [[ "$persist_ok" -eq 1 ]]; then
    printf '  %s开机持久%s   %s✔%s  %s\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$persist"
  else
    printf '  %s开机持久%s   %s-%s  %s\n' "$C_DIM" "$C_RST" "$C_DIM" "$C_RST" "$persist"
  fi
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s用法%s  %sipv6.sh [off | on | status]%s\n\n' "$C_DIM" "$C_RST" "$C_DIM" "$C_RST"
}

do_off() {
  require_linux_root
  check_ssh_ipv6_guard

  local lo_val=0
  [[ "$INCLUDE_LO" -eq 1 ]] && lo_val=1

  mkdir -p /etc/sysctl.d
  cat > "$SYSCTL_FILE" <<EOF
# Managed by https://github.com/aoomee/meta-geo-check (ipv6.sh)
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = ${lo_val}
EOF

  local sysctl_bin
  sysctl_bin=$(command -v sysctl 2>/dev/null || printf '/sbin/sysctl')
  "$sysctl_bin" -p "$SYSCTL_FILE" >/dev/null 2>&1 || true

  local p iface
  for p in /proc/sys/net/ipv6/conf/*/disable_ipv6; do
    [[ -w "$p" ]] || continue
    iface=$(basename "$(dirname "$p")")
    if [[ "$iface" == "lo" ]]; then
      printf '%s' "$lo_val" > "$p" 2>/dev/null || true
    else
      printf '1' > "$p" 2>/dev/null || true
    fi
  done

  local persist_desc="sysctl.d"
  if has_systemd; then
    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Disable IPv6 on external interfaces (meta-geo-check)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=${sysctl_bin} -p ${SYSCTL_FILE}
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || true
    persist_desc="已启用 systemd"
  elif command -v rc-update >/dev/null 2>&1; then
    rc-update add sysctl boot >/dev/null 2>&1 || true
    persist_desc="已启用 OpenRC"
  fi

  local g6 sysctl_desc="已写入 sysctl.d"
  g6=$(get_global_v6)
  [[ "$VERBOSE" -eq 1 ]] && sysctl_desc="已写入 ${SYSCTL_FILE}"

  printf '\n'
  printf '  %sIPv6%s  %s关闭%s\n' "$C_BOLD" "$C_RST" "$C_DIM" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s内核参数%s   %s✔%s  %s\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$sysctl_desc"
  printf '  %s开机持久%s   %s✔%s  %s\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$persist_desc"
  if [[ -z "$g6" ]]; then
    printf '  %s公网地址%s   %s✔%s  已清除\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST"
  else
    printf '  %s公网地址%s   %s▲%s  残留 %s\n' "$C_DIM" "$C_RST" "$C_BYELLOW" "$C_RST" "$g6"
  fi
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s✔ 完成%s  %sIPv6 已关闭（重启仍生效）%s\n\n' "$C_BGREEN" "$C_RST" "$C_DIM" "$C_RST"
}

do_on() {
  require_linux_root

  rm -f "$SYSCTL_FILE"
  if has_systemd && [[ -f "$SERVICE_FILE" ]]; then
    systemctl disable "$SERVICE_NAME" >/dev/null 2>&1 || true
    rm -f "$SERVICE_FILE"
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi

  local p
  for p in /proc/sys/net/ipv6/conf/*/disable_ipv6; do
    [[ -w "$p" ]] && printf '0' > "$p" 2>/dev/null || true
  done

  printf '\n'
  printf '  %sIPv6%s  %s恢复%s\n' "$C_BOLD" "$C_RST" "$C_DIM" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s清理配置%s   %s✔%s  已移除持久化配置\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST"
  printf '  %s内核参数%s   %s✔%s  已恢复开启\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s✔ 完成%s  %sIPv6 已恢复%s\n\n' "$C_BGREEN" "$C_RST" "$C_DIM" "$C_RST"
}

case "$ACTION" in
  off)    do_off ;;
  on)     do_on ;;
  status) do_status ;;
esac
