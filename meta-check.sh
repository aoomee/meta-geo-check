#!/usr/bin/env bash
# meta-check.sh — 检测 VPS / 代理出口 IP 是否被 Meta「送中」或误判地区
# Repo: https://github.com/aoomee/meta-geo-check
#
# 原理：并发请求 Meta 全家桶 4 个公开端点，交叉提取其内部 GeoIP 国家代码并与实际位置比对：
#   1. https://www.meta.com/legal/         -> DollyLocalizationConfig.country (不带 Accept-Language 避免偏差)
#   2. https://www.facebook.com/business/  -> "country":"XX","salesRegion"
#   3. https://www.instagram.com/          -> PolarisSiteData.country_code
#   4. https://www.whatsapp.com/           -> ipCountry:"XX"
#
# 用法：
#   ./meta-check.sh                              # 自动检测 IPv4 & IPv6 双栈
#   ./meta-check.sh -4                           # 仅检测 IPv4
#   ./meta-check.sh -6                           # 仅检测 IPv6
#   ./meta-check.sh -x socks5h://127.0.0.1:7890  # 走指定代理检测
#   ./meta-check.sh -I eth0                      # 指定出口网卡或源 IP
#   ./meta-check.sh -v                           # 显示 HTTP 状态码等调试信息
#
# 退出码：
#   0 = 正常（未送中且与实际位置一致）
#   1 = 已送中（任意端点判定为 CN）
#   2 = 地区异常（地区偏移 / 多端不一致 / 误判为受限地区）
#   3 = 检测失败（网络不通或被风控拦截）

set -uo pipefail

VERSION="1.2"
MODE="auto"
PROXY=""
IFACE=""
TIMEOUT=15
VERBOSE=0
USE_COLOR=1
[[ -t 1 ]] || USE_COLOR=0

UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
START_TS=$(date +%s)

TMP_DIR=""
cleanup() {
  [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
用法: meta-check.sh [选项] [代理URL]

选项:
  -4, --ipv4              仅检测 IPv4
  -6, --ipv6              仅检测 IPv6
  -x, --proxy <URL>       通过代理检测 (如 socks5h://127.0.0.1:7890, http://127.0.0.1:8080)
  -I, --interface <NAME>  绑定出口网卡或源 IP (多 IP VPS 适用)
  -t, --timeout <SEC>     单次请求超时秒数 (默认: 15)
  -v, --verbose           显示详细调试信息 (如 HTTP 状态码)
      --no-color          关闭终端彩色输出
  -h, --help              显示此帮助信息

退出码:
  0 = 正常  |  1 = 已送中(CN)  |  2 = 地区偏移/受限/分裂  |  3 = 检测失败
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -4|--ipv4) MODE="4"; shift ;;
    -6|--ipv6) MODE="6"; shift ;;
    -x|--proxy)
      [[ $# -ge 2 ]] || { echo "错误: $1 需要代理地址参数" >&2; exit 3; }
      PROXY="$2"; shift 2 ;;
    -I|--interface)
      [[ $# -ge 2 ]] || { echo "错误: $1 需要网卡或 IP 参数" >&2; exit 3; }
      IFACE="$2"; shift 2 ;;
    -t|--timeout)
      [[ $# -ge 2 ]] || { echo "错误: $1 需要秒数参数" >&2; exit 3; }
      TIMEOUT="$2"; shift 2 ;;
    -v|--verbose) VERBOSE=1; shift ;;
    --no-color) USE_COLOR=0; shift ;;
    -h|--help) usage; exit 0 ;;
    http://*|https://*|socks4://*|socks4a://*|socks5://*|socks5h://*)
      PROXY="$1"; shift ;;
    *)
      echo "未知参数: $1 (使用 -h 查看帮助)" >&2
      exit 3 ;;
  esac
done

if ! command -v curl >/dev/null 2>&1; then
  echo "错误: 未找到 curl，请先安装 curl" >&2
  exit 3
fi

if [[ "$USE_COLOR" -eq 1 ]]; then
  C_RED=$'\033[31m'
  C_BRED=$'\033[1;31m'
  C_GREEN=$'\033[32m'
  C_BGREEN=$'\033[1;32m'
  C_YELLOW=$'\033[33m'
  C_BYELLOW=$'\033[1;33m'
  C_CYAN=$'\033[36m'
  C_BCYAN=$'\033[1;36m'
  C_DIM=$'\033[2m'
  C_BOLD=$'\033[1m'
  C_RST=$'\033[0m'
else
  C_RED="" C_BRED="" C_GREEN="" C_BGREEN="" C_YELLOW="" C_BYELLOW=""
  C_CYAN="" C_BCYAN="" C_DIM="" C_BOLD="" C_RST=""
fi

CURL_COMPRESS=()
if curl --help all 2>/dev/null | grep -q -- '--compressed'; then
  CURL_COMPRESS=(--compressed)
fi

to_upper() {
  printf '%s' "$1" | tr '[:lower:]' '[:upper:]'
}

country_name() {
  case "$1" in
    CN) printf '中国大陆' ;;
    HK) printf '香港' ;;
    TW) printf '台湾' ;;
    MO) printf '澳门' ;;
    US) printf '美国' ;;
    JP) printf '日本' ;;
    SG) printf '新加坡' ;;
    KR) printf '韩国' ;;
    GB) printf '英国' ;;
    DE) printf '德国' ;;
    FR) printf '法国' ;;
    NL) printf '荷兰' ;;
    CA) printf '加拿大' ;;
    AU) printf '澳大利亚' ;;
    NZ) printf '新西兰' ;;
    CH) printf '瑞士' ;;
    SE) printf '瑞典' ;;
    FI) printf '芬兰' ;;
    NO) printf '挪威' ;;
    DK) printf '丹麦' ;;
    IS) printf '冰岛' ;;
    IT) printf '意大利' ;;
    ES) printf '西班牙' ;;
    PT) printf '葡萄牙' ;;
    PL) printf '波兰' ;;
    CZ) printf '捷克' ;;
    AT) printf '奥地利' ;;
    BE) printf '比利时' ;;
    LU) printf '卢森堡' ;;
    IE) printf '爱尔兰' ;;
    RO) printf '罗马尼亚' ;;
    BG) printf '保加利亚' ;;
    HU) printf '匈牙利' ;;
    GR) printf '希腊' ;;
    UA) printf '乌克兰' ;;
    RU) printf '俄罗斯' ;;
    BY) printf '白俄罗斯' ;;
    IR) printf '伊朗' ;;
    KP) printf '朝鲜' ;;
    SY) printf '叙利亚' ;;
    CU) printf '古巴' ;;
    IN) printf '印度' ;;
    MY) printf '马来西亚' ;;
    TH) printf '泰国' ;;
    VN) printf '越南' ;;
    PH) printf '菲律宾' ;;
    ID) printf '印度尼西亚' ;;
    PK) printf '巴基斯坦' ;;
    BD) printf '孟加拉国' ;;
    BR) printf '巴西' ;;
    MX) printf '墨西哥' ;;
    AR) printf '阿根廷' ;;
    CL) printf '智利' ;;
    CO) printf '哥伦比亚' ;;
    TR) printf '土耳其' ;;
    AE) printf '阿联酋' ;;
    SA) printf '沙特阿拉伯' ;;
    IL) printf '以色列' ;;
    ZA) printf '南非' ;;
    EG) printf '埃及' ;;
    NG) printf '尼日利亚' ;;
    *)  printf '' ;;
  esac
}

is_restricted_cc() {
  case "$1" in
    CN|IR|KP|SY|CU|RU) return 0 ;;
    *) return 1 ;;
  esac
}

format_cc() {
  local cc="$1" cn
  cn=$(country_name "$cc")
  if [[ -n "$cn" ]]; then
    printf '%s (%s)' "$cn" "$cc"
  else
    printf '%s' "$cc"
  fi
}

print_banner() {
  local mode_text="IPv4 / IPv6 双栈"
  if [[ -n "$PROXY" && "$MODE" == "auto" ]]; then
    mode_text="代理模式"
  elif [[ "$MODE" == "4" ]]; then
    mode_text="仅 IPv4"
  elif [[ "$MODE" == "6" ]]; then
    mode_text="仅 IPv6"
  fi

  printf '\n'
  printf '%s━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━%s\n' "$C_CYAN" "$C_RST"
  printf '  %sMeta 送中检测%s  %s·  v%s  ·  %s%s\n' \
    "$C_BOLD" "$C_RST" "$C_DIM" "$VERSION" "$mode_text" "$C_RST"
  printf '%s━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━%s\n' "$C_CYAN" "$C_RST"
  if [[ -n "$PROXY" ]]; then
    printf '  %s代理通道%s  %s\n' "$C_DIM" "$C_RST" "$PROXY"
  fi
  if [[ -n "$IFACE" ]]; then
    printf '  %s绑定出口%s  %s\n' "$C_DIM" "$C_RST" "$IFACE"
  fi
  printf '\n'
}

print_footer() {
  local end_ts elapsed now_str
  end_ts=$(date +%s)
  elapsed=$((end_ts - START_TS))
  now_str=$(date '+%Y-%m-%d %H:%M:%S')
  printf '%s──────────────────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"
  printf '  %s检测完成  ·  耗时 %ss  ·  四源: Meta / FB / IG / WA  ·  %s%s\n\n' \
    "$C_DIM" "$elapsed" "$now_str" "$C_RST"
}

build_curl_base() {
  local ip_ver="$1"
  CURL_BASE=(curl -sL --max-time "$TIMEOUT" ${CURL_COMPRESS[@]+"${CURL_COMPRESS[@]}"})
  [[ "$ip_ver" == "4" ]] && CURL_BASE+=(-4)
  [[ "$ip_ver" == "6" ]] && CURL_BASE+=(-6)
  [[ -n "$PROXY" ]] && CURL_BASE+=(-x "$PROXY")
  [[ -n "$IFACE" ]] && CURL_BASE+=(--interface "$IFACE")
}

json_field() {
  local json="$1" key="$2"
  printf '%s' "$json" \
    | grep -oE "\"${key}\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" \
    | head -n 1 \
    | sed -E "s/^\"${key}\"[[:space:]]*:[[:space:]]*\"([^\"]*)\"$/\1/"
}

fetch_to_file() {
  local out_body="$1" out_code="$2" url="$3"
  shift 3
  local code
  code=$("${CURL_BASE[@]}" "$@" -o "$out_body" -w '%{http_code}' "$url" 2>/dev/null) || true
  printf '%s' "${code:-000}" > "$out_code"
}

parse_meta_legal_file() {
  local f="$1" c=""
  [[ -s "$f" ]] || return 0
  c=$(grep -oE 'DollyLocalizationConfig[^}]{0,200}"country"[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"' "$f" \
    | grep -oE '"country"[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"' \
    | head -n 1 | sed -E 's/.*"([A-Za-z]{2})".*/\1/')
  if [[ -z "$c" ]]; then
    c=$(grep -oE '"country"[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"' "$f" \
      | head -n 1 | sed -E 's/.*"([A-Za-z]{2})".*/\1/')
  fi
  to_upper "$c"
}

parse_fb_business_file() {
  local f="$1" c=""
  [[ -s "$f" ]] || return 0
  c=$(grep -oE '"country"[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"[[:space:]]*,[[:space:]]*"salesRegion"' "$f" \
    | head -n 1 | sed -E 's/.*"country"[[:space:]]*:[[:space:]]*"([A-Za-z]{2})".*/\1/')
  to_upper "$c"
}

parse_instagram_file() {
  local f="$1" c=""
  [[ -s "$f" ]] || return 0
  c=$(grep -oE 'PolarisSiteData[^}]{0,200}"country_code"[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"' "$f" \
    | grep -oE '"country_code"[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"' \
    | head -n 1 | sed -E 's/.*"([A-Za-z]{2})".*/\1/')
  if [[ -z "$c" ]]; then
    c=$(grep -oE '"country_code"[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"' "$f" \
      | head -n 1 | sed -E 's/.*"([A-Za-z]{2})".*/\1/')
  fi
  to_upper "$c"
}

parse_whatsapp_file() {
  local f="$1" c=""
  [[ -s "$f" ]] || return 0
  c=$(grep -oE '"?ipCountry"?[[:space:]]*:[[:space:]]*"[A-Za-z]{2}"' "$f" \
    | head -n 1 | sed -E 's/.*ipCountry"?[[:space:]]*:[[:space:]]*"([A-Za-z]{2})".*/\1/')
  to_upper "$c"
}

file_is_blocked() {
  local f="$1"
  [[ -s "$f" ]] && grep -qE '__rd_verify_|executeChallenge|Temporarily Blocked' "$f" 2>/dev/null
}

fetch_real_ip_info() {
  REAL_IP=""
  REAL_CC=""
  REAL_CITY=""
  REAL_ORG=""

  local body
  # 1. ipinfo.io
  body=$("${CURL_BASE[@]}" -A "curl/8.0" "https://ipinfo.io/json" 2>/dev/null) || true
  if [[ "$body" == *'"ip"'* ]]; then
    REAL_IP=$(json_field "$body" "ip")
    REAL_CC=$(to_upper "$(json_field "$body" "country")")
    REAL_CITY=$(json_field "$body" "city")
    REAL_ORG=$(json_field "$body" "org")
    [[ -n "$REAL_IP" && -n "$REAL_CC" ]] && return 0
  fi

  # 2. api.ip.sb
  body=$("${CURL_BASE[@]}" -A "$UA" "https://api.ip.sb/geoip" 2>/dev/null) || true
  if [[ "$body" == *'"ip"'* ]]; then
    REAL_IP=$(json_field "$body" "ip")
    REAL_CC=$(to_upper "$(json_field "$body" "country_code")")
    REAL_CITY=$(json_field "$body" "city")
    REAL_ORG=$(json_field "$body" "organization")
    [[ -n "$REAL_IP" && -n "$REAL_CC" ]] && return 0
  fi

  # 3. ifconfig.co
  body=$("${CURL_BASE[@]}" -A "$UA" "https://ifconfig.co/json" 2>/dev/null) || true
  if [[ "$body" == *'"ip"'* ]]; then
    REAL_IP=$(json_field "$body" "ip")
    REAL_CC=$(to_upper "$(json_field "$body" "country_iso")")
    REAL_CITY=$(json_field "$body" "city")
    REAL_ORG=$(json_field "$body" "asn_org")
    [[ -n "$REAL_IP" && -n "$REAL_CC" ]] && return 0
  fi

  # 4. Cloudflare trace fallback
  body=$("${CURL_BASE[@]}" -A "curl/8.0" "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null) || true
  if [[ "$body" == *'ip='* ]]; then
    REAL_IP=$(printf '%s\n' "$body" | sed -n 's/^ip=//p' | head -n 1)
    REAL_CC=$(to_upper "$(printf '%s\n' "$body" | sed -n 's/^loc=//p' | head -n 1)")
    [[ -n "$REAL_IP" ]] && return 0
  fi

  return 1
}

format_probe_line() {
  local cc="$1" code="$2" body_file="$3"
  local dbg=""
  [[ "$VERBOSE" -eq 1 ]] && dbg=" ${C_DIM}[HTTP ${code}]${C_RST}"

  if [[ -n "$cc" ]]; then
    local name
    name=$(format_cc "$cc")
    if [[ "$cc" == "CN" ]]; then
      printf '%s%s%s  %s✖ 已送中%s%s' "$C_BRED" "$name" "$C_RST" "$C_RED" "$C_RST" "$dbg"
    elif is_restricted_cc "$cc" && [[ "$cc" != "$REAL_CC" ]]; then
      printf '%s%s%s  %s✖ 误判为受限地区%s%s' "$C_BRED" "$name" "$C_RST" "$C_RED" "$C_RST" "$dbg"
    elif [[ -n "$REAL_CC" && "$cc" != "$REAL_CC" ]]; then
      printf '%s%s%s  %s▲ 与实际位置不一致%s%s' "$C_BYELLOW" "$name" "$C_RST" "$C_YELLOW" "$C_RST" "$dbg"
    else
      printf '%s%s%s  %s✔ 与实际位置一致%s%s' "$C_BGREEN" "$name" "$C_RST" "$C_GREEN" "$C_RST" "$dbg"
    fi
  elif file_is_blocked "$body_file" || [[ "$code" == "403" || "$code" == "451" ]]; then
    printf '%s请求被风控拦截%s%s' "$C_YELLOW" "$C_RST" "$dbg"
  elif [[ "$code" == "000" || -z "$code" ]]; then
    printf '%s连接超时或无法访问%s%s' "$C_YELLOW" "$C_RST" "$dbg"
  else
    printf '%s未能获取地区信息%s%s' "$C_YELLOW" "$C_RST" "$dbg"
  fi
}

join_list() {
  local sep="$1"
  shift
  local out="" item
  for item in "$@"; do
    [[ -n "$out" ]] && out+="$sep"
    out+="$item"
  done
  printf '%s' "$out"
}

run_check() {
  local label="$1" ip_ver="$2"
  build_curl_base "$ip_ver"

  local ip_ok=1
  if ! fetch_real_ip_info; then
    ip_ok=0
    if [[ "$MODE" == "auto" && "$ip_ver" == "6" ]]; then
      printf '  %s○%s %s%-5s%s %s当前机器无公网 IPv6，已跳过%s\n\n' \
        "$C_DIM" "$C_RST" "$C_DIM" "$label" "$C_RST" "$C_DIM" "$C_RST"
      return 99
    fi
  fi

  local work="${TMP_DIR}/stack_${ip_ver:-proxy}"
  mkdir -p "$work"

  local -a BASE_HEADERS=(
    -A "$UA"
    -H "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
    -H "Sec-Fetch-Mode: navigate"
    -H "Sec-Fetch-Site: none"
    -H "Sec-Fetch-Dest: document"
  )
  local -a LANG_HEADERS=(
    "${BASE_HEADERS[@]}"
    -H "Accept-Language: en-US,en;q=0.9"
  )

  # 并发请求 Meta 全家桶 4 个公开端点
  fetch_to_file "$work/meta.html" "$work/meta.code" "https://www.meta.com/legal/" "${BASE_HEADERS[@]}" &
  local pid_meta=$!
  fetch_to_file "$work/fb.html"   "$work/fb.code"   "https://www.facebook.com/business/" "${LANG_HEADERS[@]}" &
  local pid_fb=$!
  fetch_to_file "$work/ig.html"   "$work/ig.code"   "https://www.instagram.com/" "${LANG_HEADERS[@]}" &
  local pid_ig=$!
  fetch_to_file "$work/wa.html"   "$work/wa.code"   "https://www.whatsapp.com/" "${LANG_HEADERS[@]}" &
  local pid_wa=$!

  wait "$pid_meta" "$pid_fb" "$pid_ig" "$pid_wa" 2>/dev/null || true

  local meta_code fb_code ig_code wa_code
  meta_code=$(cat "$work/meta.code" 2>/dev/null || printf '000')
  fb_code=$(cat "$work/fb.code" 2>/dev/null || printf '000')
  ig_code=$(cat "$work/ig.code" 2>/dev/null || printf '000')
  wa_code=$(cat "$work/wa.code" 2>/dev/null || printf '000')

  local meta_cc fb_cc ig_cc wa_cc
  meta_cc=$(parse_meta_legal_file "$work/meta.html")
  fb_cc=$(parse_fb_business_file "$work/fb.html")
  ig_cc=$(parse_instagram_file "$work/ig.html")
  wa_cc=$(parse_whatsapp_file "$work/wa.html")

  # 统计 4 源结果
  local -a names=("Meta 官网" "Facebook" "Instagram" "WhatsApp")
  local -a codes=("$meta_cc" "$fb_cc" "$ig_cc" "$wa_cc")
  local -a cn_list=() restricted_list=() diff_list=() valid_ccs=()
  local ok_cnt=0 i nm cc first_cc="" all_same=1

  for i in 0 1 2 3; do
    nm="${names[$i]}"
    cc="${codes[$i]}"
    [[ -z "$cc" ]] && continue
    ((ok_cnt+=1))
    valid_ccs+=("$cc")
    if [[ -z "$first_cc" ]]; then
      first_cc="$cc"
    elif [[ "$cc" != "$first_cc" ]]; then
      all_same=0
    fi

    if [[ "$cc" == "CN" ]]; then
      cn_list+=("$nm")
    elif is_restricted_cc "$cc" && [[ "$cc" != "$REAL_CC" ]]; then
      restricted_list+=("${nm}→$(format_cc "$cc")")
    elif [[ -n "$REAL_CC" && "$cc" != "$REAL_CC" ]]; then
      diff_list+=("${nm}→$(format_cc "$cc")")
    fi
  done

  # 综合判定
  local rc=0 dot_color="$C_BGREEN" bar_color="$C_GREEN" verdict=""
  if [[ "${#cn_list[@]}" -gt 0 ]]; then
    rc=1
    dot_color="$C_BRED"
    bar_color="$C_RED"
    if [[ "${#cn_list[@]}" -eq "$ok_cnt" ]]; then
      verdict="${C_BRED}✖ 已送中${C_RST}  ${C_DIM}Meta 全家桶均判定为中国大陆 (CN)${C_RST}"
    else
      verdict="${C_BRED}✖ 已送中${C_RST}  ${C_DIM}$(join_list '、' "${cn_list[@]}") 已判定为中国大陆 (CN)${C_RST}"
    fi
  elif [[ "$ok_cnt" -eq 0 ]]; then
    rc=3
    dot_color="$C_BYELLOW"
    bar_color="$C_YELLOW"
    verdict="${C_BYELLOW}? 检测失败${C_RST}  ${C_DIM}无法读取地区，请检查网络或代理${C_RST}"
  elif [[ "${#restricted_list[@]}" -gt 0 ]]; then
    rc=2
    dot_color="$C_BRED"
    bar_color="$C_RED"
    verdict="${C_BRED}✖ 误判为受限地区${C_RST}  ${C_DIM}$(join_list '，' "${restricted_list[@]}")${C_RST}"
  elif [[ "$all_same" -eq 0 ]]; then
    rc=2
    dot_color="$C_BYELLOW"
    bar_color="$C_YELLOW"
    if [[ "${#diff_list[@]}" -gt 0 ]]; then
      verdict="${C_BYELLOW}▲ 判定不一致${C_RST}  ${C_DIM}偏移项: $(join_list '，' "${diff_list[@]}")${C_RST}"
    else
      verdict="${C_BYELLOW}▲ 判定不一致${C_RST}  ${C_DIM}各平台识别地区存在差异，存在风控风险${C_RST}"
    fi
  elif [[ -n "$REAL_CC" && "$first_cc" != "$REAL_CC" ]]; then
    rc=2
    dot_color="$C_BYELLOW"
    bar_color="$C_YELLOW"
    verdict="${C_BYELLOW}▲ 地区偏移${C_RST}  ${C_DIM}实际为 $(format_cc "$REAL_CC")，但 Meta 系均识别为 $(format_cc "$first_cc")${C_RST}"
  else
    rc=0
    dot_color="$C_BGREEN"
    bar_color="$C_GREEN"
    if [[ "$ok_cnt" -eq 4 ]]; then
      verdict="${C_BGREEN}✔ 正常未送中${C_RST}  ${C_DIM}4 项均识别为 $(format_cc "$first_cc")，与实际位置一致${C_RST}"
    else
      verdict="${C_BGREEN}✔ 正常未送中${C_RST}  ${C_DIM}${ok_cnt}/4 项成功，均识别为 $(format_cc "$first_cc")${C_RST}"
    fi
  fi

  # 渲染卡片
  printf '  %s●%s %s%s%s  %s%s%s\n' \
    "$dot_color" "$C_RST" \
    "$C_BOLD" "$label" "$C_RST" \
    "$C_BCYAN" "${REAL_IP:-未知出口}" "$C_RST"

  if [[ "$ip_ok" -eq 1 ]]; then
    local geo_str
    geo_str=$(format_cc "${REAL_CC:-未知}")
    [[ -n "$REAL_CITY" ]] && geo_str+=" · ${REAL_CITY}"
    [[ -n "$REAL_ORG" ]] && geo_str+="  ${C_DIM}(${REAL_ORG})${C_RST}"
    printf '  %s│%s %s实际位置  %s  %s\n' "$bar_color" "$C_RST" "$C_DIM" "$C_RST" "$geo_str"
  else
    printf '  %s│%s %s实际位置  %s  %s获取失败（已继续检测 Meta）%s\n' \
      "$bar_color" "$C_RST" "$C_DIM" "$C_RST" "$C_YELLOW" "$C_RST"
  fi

  printf '  %s│%s %sMeta 官网 %s  %s\n' \
    "$bar_color" "$C_RST" "$C_DIM" "$C_RST" \
    "$(format_probe_line "$meta_cc" "$meta_code" "$work/meta.html")"

  printf '  %s│%s %sFacebook  %s  %s\n' \
    "$bar_color" "$C_RST" "$C_DIM" "$C_RST" \
    "$(format_probe_line "$fb_cc" "$fb_code" "$work/fb.html")"

  printf '  %s│%s %sInstagram %s  %s\n' \
    "$bar_color" "$C_RST" "$C_DIM" "$C_RST" \
    "$(format_probe_line "$ig_cc" "$ig_code" "$work/ig.html")"

  printf '  %s│%s %sWhatsApp  %s  %s\n' \
    "$bar_color" "$C_RST" "$C_DIM" "$C_RST" \
    "$(format_probe_line "$wa_cc" "$wa_code" "$work/wa.html")"

  printf '  %s└%s %s检测结论  %s  %s\n\n' \
    "$bar_color" "$C_RST" "$C_DIM" "$C_RST" "$verdict"

  return "$rc"
}

merge_rc() {
  local cur="$1" nxt="$2"
  [[ "$nxt" -eq 99 ]] && { printf '%s' "$cur"; return; }
  [[ "$cur" -eq 99 ]] && { printf '%s' "$nxt"; return; }
  # 优先级: 1(送中) > 2(异常/偏移) > 3(失败) > 0(正常)
  if [[ "$cur" -eq 1 || "$nxt" -eq 1 ]]; then printf '1'
  elif [[ "$cur" -eq 2 || "$nxt" -eq 2 ]]; then printf '2'
  elif [[ "$cur" -eq 3 || "$nxt" -eq 3 ]]; then printf '3'
  else printf '0'
  fi
}

TMP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t meta-check)

print_banner

FINAL_RC=99

if [[ -n "$PROXY" && "$MODE" == "auto" ]]; then
  run_check "代理出口" ""
  FINAL_RC=$?
elif [[ "$MODE" == "4" ]]; then
  run_check "IPv4" "4"
  FINAL_RC=$?
elif [[ "$MODE" == "6" ]]; then
  run_check "IPv6" "6"
  FINAL_RC=$?
else
  run_check "IPv4" "4"
  FINAL_RC=$(merge_rc "$FINAL_RC" "$?")
  run_check "IPv6" "6"
  FINAL_RC=$(merge_rc "$FINAL_RC" "$?")
fi

print_footer

[[ "$FINAL_RC" -eq 99 ]] && FINAL_RC=3
exit "$FINAL_RC"
