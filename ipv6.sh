#!/usr/bin/env bash
# ipv6.sh — 安全、持久化、可一键恢复的 Linux VPS IPv6 开关
# Repo: https://github.com/aoomee/meta-geo-check
#
# 特性：
#   - 写入标准 /etc/sysctl.d/99-disable-ipv6.conf（兼容 Debian 13 / Ubuntu / CentOS / Alpine）
#   - 默认保留 lo 回环 (::1)，避免 Nginx / Docker / Xray 等本机服务报错
#   - systemd 系统自动补挂 network-online.target 持久化，防止 Netplan / cloud-init 重启还原
#   - 内置 SSH over IPv6 防自锁检测，防止把当前会话踢断线
#
# 用法：
#   ./ipv6.sh off              # 关闭外网 IPv6（重启持久生效）
#   ./ipv6.sh on               # 恢复 IPv6 并清理所有配置
#   ./ipv6.sh status           # 查看当前状态（默认）
#   ./ipv6.sh off --include-lo # 同时关闭 lo 回环 IPv6
#   ./ipv6.sh off --force      # 跳过 SSH IPv6 防自锁检查

set -uo pipefail

ACTION=""
INCLUDE_LO=0
FORCE=0
USE_COLOR=1
[[ -t 1 ]] || USE_COLOR=0

SYSCTL_FILE="/etc/sysctl.d/99-disable-ipv6.conf"
SERVICE_NAME="disable-ipv6.service"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}"

usage() {
  cat <<'EOF'
用法: ipv6.sh [off|on|status] [选项]

命令:
  off             关闭外网 IPv6（立即生效 + 重启持久）
  on              恢复 IPv6 并清理本脚本写入的配置
  status          查看当前 IPv6 状态（默认）

选项:
  --include-lo    关闭时同时禁用 lo 回环 IPv6 (::1)
  --force         跳过 SSH over IPv6 防自锁检测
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
    --no-color)   USE_COLOR=0; shift ;;
    -h|--help)    usage; exit 0 ;;
    *)
      echo "未知参数: $1 (使用 -h 查看帮助)" >&2
      exit 1 ;;
  esac
done

[[ -z "$ACTION" ]] && ACTION="status"

if [[ "$USE_COLOR" -eq 1 ]]; then
  C_RED=$'\033[31m'
  C_BRED=$'\033[1;31m'
  C_BGREEN=$'\033[1;32m'
  C_BYELLOW=$'\033[1;33m'
  C_BCYAN=$'\033[1;36m'
  C_DIM=$'\033[2m'
  C_BOLD=$'\033[1m'
  C_RST=$'\033[0m'
else
  C_RED="" C_BRED="" C_BGREEN="" C_BYELLOW="" C_BCYAN="" C_DIM="" C_BOLD="" C_RST=""
fi

has_systemd() {
  command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]
}

require_linux_root() {
  if [[ "$(uname -s)" != "Linux" ]]; then
    printf '\n  %s✖ 错误%s  此脚本仅支持 Linux VPS\n\n' "$C_BRED" "$C_RST" >&2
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
    printf '\n  %s✖ 拦截%s  检测到当前 SSH 正通过 IPv6 (%s) 连接\n' "$C_BRED" "$C_RST" "$client_ip"
    printf '  %s        直接关闭会导致断连，请改用 IPv4 登录或加 --force 强制执行%s\n\n' "$C_DIM" "$C_RST"
    exit 1
  fi
}

get_global_v6() {
  if command -v ip >/dev/null 2>&1; then
    ip -6 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n 1
  fi
}

do_status() {
  local all_v="未知" def_v="未知" lo_v="未知" g6="" persist="未配置"
  [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && all_v=$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)
  [[ -r /proc/sys/net/ipv6/conf/default/disable_ipv6 ]] && def_v=$(cat /proc/sys/net/ipv6/conf/default/disable_ipv6)
  [[ -r /proc/sys/net/ipv6/conf/lo/disable_ipv6 ]] && lo_v=$(cat /proc/sys/net/ipv6/conf/lo/disable_ipv6)
  g6=$(get_global_v6)

  if [[ -f "$SYSCTL_FILE" && -f "$SERVICE_FILE" ]]; then
    persist="已配置 (sysctl.d + systemd)"
  elif [[ -f "$SYSCTL_FILE" ]]; then
    persist="已配置 (sysctl.d)"
  fi

  printf '\n'
  printf '  %sIPv6%s  %s当前状态%s\n' "$C_BOLD" "$C_RST" "$C_DIM" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  if [[ "$all_v" == "1" ]]; then
    printf '  %s内核开关%s   %s已关闭%s  %s(all=%s default=%s lo=%s)%s\n' \
      "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$C_DIM" "$all_v" "$def_v" "$lo_v" "$C_RST"
  elif [[ "$all_v" == "0" ]]; then
    printf '  %s内核开关%s   %s已开启%s  %s(all=%s default=%s lo=%s)%s\n' \
      "$C_DIM" "$C_RST" "$C_BYELLOW" "$C_RST" "$C_DIM" "$all_v" "$def_v" "$lo_v" "$C_RST"
  else
    printf '  %s内核开关%s   %s不可用 (内核未启用 IPv6)%s\n' "$C_DIM" "$C_RST" "$C_DIM" "$C_RST"
  fi
  printf '  %s公网地址%s   %s\n' "$C_DIM" "$C_RST" "${g6:-无}"
  printf '  %s开机持久%s   %s\n' "$C_DIM" "$C_RST" "$persist"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s用法%s  %sipv6.sh off%s 关闭  %s·%s  %sipv6.sh on%s 恢复\n\n' \
    "$C_DIM" "$C_RST" "$C_BCYAN" "$C_RST" "$C_DIM" "$C_RST" "$C_BCYAN" "$C_RST"
}

do_off() {
  require_linux_root
  check_ssh_ipv6_guard

  local lo_val=0 lo_note="保留 lo 回环避免服务报错"
  if [[ "$INCLUDE_LO" -eq 1 ]]; then
    lo_val=1
    lo_note="含 lo 回环一并关闭"
  fi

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

  # 逐网卡补刷，确保已 UP 的网卡立刻清除 IPv6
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
    persist_desc="sysctl.d + systemd (防 Netplan 重启还原)"
  elif command -v rc-update >/dev/null 2>&1; then
    rc-update add sysctl boot >/dev/null 2>&1 || true
    persist_desc="sysctl.d + OpenRC"
  fi

  local g6
  g6=$(get_global_v6)

  printf '\n'
  printf '  %sIPv6%s  %s关闭外网 IPv6%s\n' "$C_BOLD" "$C_RST" "$C_DIM" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s内核参数%s   %s✔%s  已写入 %s\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$SYSCTL_FILE"
  printf '  %s开机持久%s   %s✔%s  %s\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$persist_desc"
  if [[ -z "$g6" ]]; then
    printf '  %s公网地址%s   %s✔%s  已清除 %s(%s)%s\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST" "$C_DIM" "$lo_note" "$C_RST"
  else
    printf '  %s公网地址%s   %s▲%s  仍残留 %s %s(建议重启生效)%s\n' "$C_DIM" "$C_RST" "$C_BYELLOW" "$C_RST" "$g6" "$C_DIM" "$C_RST"
  fi
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s✔ 完成%s  %sIPv6 已关闭，重启仍生效%s\n\n' "$C_BGREEN" "$C_RST" "$C_DIM" "$C_RST"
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
  printf '  %sIPv6%s  %s恢复外网 IPv6%s\n' "$C_BOLD" "$C_RST" "$C_DIM" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s清理配置%s   %s✔%s  已移除 sysctl 与开机服务\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST"
  printf '  %s内核参数%s   %s✔%s  已恢复 IPv6 (disable_ipv6=0)\n' "$C_DIM" "$C_RST" "$C_BGREEN" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s✔ 完成%s  %sIPv6 已恢复（若未自动重获地址请重启网络或机器）%s\n\n' "$C_BGREEN" "$C_RST" "$C_DIM" "$C_RST"
}

case "$ACTION" in
  off)    do_off ;;
  on)     do_on ;;
  status) do_status ;;
esac
