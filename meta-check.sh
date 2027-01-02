#!/usr/bin/env bash
# meta-check.sh — 检测 VPS / 代理出口 IP 是否被 Meta「送中」或误判地区
# Repo: https://github.com/aoomee/meta-geo-check
#
# 用法：
#   ./meta-check.sh                              # 自动检测 IPv4 & IPv6
#   ./meta-check.sh -4                           # 仅检测 IPv4
#   ./meta-check.sh -6                           # 仅检测 IPv6
#   ./meta-check.sh -x socks5h://127.0.0.1:7890  # 走指定代理
#   ./meta-check.sh -I eth0                      # 指定出口网卡或源 IP
#   ./meta-check.sh -v                           # 显示 ASN / HTTP 状态码
#
# 退出码：0=正常  1=送中(CN)  2=受限/偏移/不一致  3=检测失败

set -uo pipefail

MODE="auto"
PROXY=""
IFACE=""
TIMEOUT=15
VERBOSE=0
USE_COLOR=1
[[ -t 1 ]] || USE_COLOR=0

UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
META_AI_DOC_ID="d5ff0463f8b75bb1fef52160099fcd8c"

TMP_DIR=""
cleanup() {
  [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
用法: meta-check.sh [选项] [代理URL]

  -4, --ipv4              仅检测 IPv4
  -6, --ipv6              仅检测 IPv6
  -x, --proxy <URL>       通过代理检测 (如 socks5h://127.0.0.1:7890)
  -I, --interface <NAME>  绑定出口网卡或源 IP
  -t, --timeout <SEC>     超时秒数 (默认: 15)
  -v, --verbose           显示 ASN 及 HTTP 状态码
      --no-color          关闭彩色输出
  -h, --help              显示帮助

退出码: 0=正常  1=送中(CN)  2=异常/偏移/受限  3=失败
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
  echo "错误: 未找到 curl" >&2
  exit 3
fi

if [[ "$USE_COLOR" -eq 1 ]]; then
  C_RED=$'\033[31m'
  C_BRED=$'\033[1;31m'
  C_GREEN=$'\033[32m'
  C_BGREEN=$'\033[1;32m'
  C_YELLOW=$'\033[33m'
  C_BYELLOW=$'\033[1;33m'
  C_BCYAN=$'\033[1;36m'
  C_DIM=$'\033[2m'
  C_BOLD=$'\033[1m'
  C_RST=$'\033[0m'
else
  C_RED="" C_BRED="" C_GREEN="" C_BGREEN="" C_YELLOW="" C_BYELLOW=""
  C_BCYAN="" C_DIM="" C_BOLD="" C_RST=""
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
    SA) printf '沙特' ;;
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

cc_with_cn() {
  local cc="$1" cn
  cn=$(country_name "$cc")
  if [[ -n "$cn" ]]; then
    printf '%s %s' "$cc" "$cn"
  else
    printf '%s' "$cc"
  fi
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

parse_meta_ai_file() {
  # Sets META_AI_STATE (ok|blocked|unknown) and META_AI_DETAIL
  local f="$1"
  META_AI_STATE="unknown"
  META_AI_DETAIL=""
  [[ -s "$f" ]] || return 0

  local cause tos
  cause=$(grep -oE '"cause"[[:space:]]*:[[:space:]]*"[A-Za-z0-9_-]+"' "$f" \
    | head -n 1 | sed -E 's/.*"cause"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/')
  tos=$(grep -oE '"tosRegion"[[:space:]]*:[[:space:]]*"[A-Za-z0-9_-]+"' "$f" \
    | head -n 1 | sed -E 's/.*"tosRegion"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/')

  if [[ -n "$cause" ]]; then
    META_AI_STATE="blocked"
    META_AI_DETAIL="$cause"
  elif [[ -n "$tos" ]]; then
    local tos_up
    tos_up=$(to_upper "$tos")
    case "$tos_up" in
      CN|*BLOCK*|*RESTRICT*|*UNSUPPORTED*)
        META_AI_STATE="blocked"
        META_AI_DETAIL="$tos_up"
        ;;
      *)
        META_AI_STATE="ok"
        META_AI_DETAIL="$tos_up"
        ;;
    esac
  fi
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
  body=$("${CURL_BASE[@]}" -A "curl/8.0" "https://ipinfo.io/json" 2>/dev/null) || true
  if [[ "$body" == *'"ip"'* ]]; then
    REAL_IP=$(json_field "$body" "ip")
    REAL_CC=$(to_upper "$(json_field "$body" "country")")
    REAL_CITY=$(json_field "$body" "city")
    REAL_ORG=$(json_field "$body" "org")
    [[ -n "$REAL_IP" && -n "$REAL_CC" ]] && return 0
  fi

  body=$("${CURL_BASE[@]}" -A "$UA" "https://api.ip.sb/geoip" 2>/dev/null) || true
  if [[ "$body" == *'"ip"'* ]]; then
    REAL_IP=$(json_field "$body" "ip")
    REAL_CC=$(to_upper "$(json_field "$body" "country_code")")
    REAL_CITY=$(json_field "$body" "city")
    REAL_ORG=$(json_field "$body" "organization")
    [[ -n "$REAL_IP" && -n "$REAL_CC" ]] && return 0
  fi

  body=$("${CURL_BASE[@]}" -A "$UA" "https://ifconfig.co/json" 2>/dev/null) || true
  if [[ "$body" == *'"ip"'* ]]; then
    REAL_IP=$(json_field "$body" "ip")
    REAL_CC=$(to_upper "$(json_field "$body" "country_iso")")
    REAL_CITY=$(json_field "$body" "city")
    REAL_ORG=$(json_field "$body" "asn_org")
    [[ -n "$REAL_IP" && -n "$REAL_CC" ]] && return 0
  fi

  body=$("${CURL_BASE[@]}" -A "curl/8.0" "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null) || true
  if [[ "$body" == *'ip='* ]]; then
    REAL_IP=$(printf '%s\n' "$body" | sed -n 's/^ip=//p' | head -n 1)
    REAL_CC=$(to_upper "$(printf '%s\n' "$body" | sed -n 's/^loc=//p' | head -n 1)")
    [[ -n "$REAL_IP" ]] && return 0
  fi

  return 1
}

print_row() {
  local svc="$1" cc="$2" code="$3" body_file="$4"
  local dbg=""
  [[ "$VERBOSE" -eq 1 ]] && dbg="  ${C_DIM}[${code}]${C_RST}"

  if [[ -n "$cc" ]]; then
    local cn
    cn=$(country_name "$cc")
    if [[ "$cc" == "CN" ]]; then
      printf '  %s%-10s%s %s✖  %s%s  %s%s · 送中%s%s\n' \
        "$C_DIM" "$svc" "$C_RST" "$C_BRED" "$cc" "$C_RST" "$C_RED" "${cn:-$cc}" "$C_RST" "$dbg"
    elif is_restricted_cc "$cc" && [[ "$cc" != "$REAL_CC" ]]; then
      printf '  %s%-10s%s %s✖  %s%s  %s%s · 受限%s%s\n' \
        "$C_DIM" "$svc" "$C_RST" "$C_BRED" "$cc" "$C_RST" "$C_RED" "${cn:-$cc}" "$C_RST" "$dbg"
    elif [[ -n "$REAL_CC" && "$cc" != "$REAL_CC" ]]; then
      printf '  %s%-10s%s %s▲  %s%s  %s%s · 偏移%s%s\n' \
        "$C_DIM" "$svc" "$C_RST" "$C_BYELLOW" "$cc" "$C_RST" "$C_YELLOW" "${cn:-$cc}" "$C_RST" "$dbg"
    else
      printf '  %s%-10s%s %s✔  %s%s  %s%s%s\n' \
        "$C_DIM" "$svc" "$C_RST" "$C_BGREEN" "$cc" "$C_RST" "${cn:-}" "" "$dbg"
    fi
  elif file_is_blocked "$body_file" || [[ "$code" == "403" || "$code" == "451" ]]; then
    printf '  %s%-10s%s %s-  --  拦截%s%s\n' "$C_DIM" "$svc" "$C_RST" "$C_YELLOW" "$C_RST" "$dbg"
  elif [[ "$code" == "000" || -z "$code" ]]; then
    printf '  %s%-10s%s %s-  --  超时%s%s\n' "$C_DIM" "$svc" "$C_RST" "$C_YELLOW" "$C_RST" "$dbg"
  else
    printf '  %s%-10s%s %s-  --  未知%s%s\n' "$C_DIM" "$svc" "$C_RST" "$C_YELLOW" "$C_RST" "$dbg"
  fi
}

print_meta_ai_row() {
  local state="$1" detail="$2" code="$3" body_file="$4"
  local dbg=""
  [[ "$VERBOSE" -eq 1 ]] && dbg="  ${C_DIM}[${code}]${C_RST}"

  if [[ "$state" == "ok" ]]; then
    printf '  %s%-10s%s %s✔  OK%s  可用 %s(%s)%s%s\n' \
      "$C_DIM" "Meta AI" "$C_RST" "$C_BGREEN" "$C_RST" "$C_DIM" "$detail" "$C_RST" "$dbg"
  elif [[ "$state" == "blocked" ]]; then
    printf '  %s%-10s%s %s✖  NO%s  %s不可用%s %s(%s)%s%s\n' \
      "$C_DIM" "Meta AI" "$C_RST" "$C_BRED" "$C_RST" "$C_RED" "$C_RST" "$C_DIM" "$detail" "$C_RST" "$dbg"
  elif file_is_blocked "$body_file" || [[ "$code" == "403" || "$code" == "451" ]]; then
    printf '  %s%-10s%s %s-  --  拦截%s%s\n' "$C_DIM" "Meta AI" "$C_RST" "$C_YELLOW" "$C_RST" "$dbg"
  elif [[ "$code" == "000" || -z "$code" ]]; then
    printf '  %s%-10s%s %s-  --  超时%s%s\n' "$C_DIM" "Meta AI" "$C_RST" "$C_YELLOW" "$C_RST" "$dbg"
  else
    printf '  %s%-10s%s %s-  --  未知%s%s\n' "$C_DIM" "Meta AI" "$C_RST" "$C_YELLOW" "$C_RST" "$dbg"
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
  local -a AI_HEADERS=(
    -A "$UA"
    -H "Content-Type: application/json"
    -H "Origin: https://www.meta.ai"
    -H "Referer: https://www.meta.ai/"
    -d "{\"doc_id\":\"${META_AI_DOC_ID}\",\"variables\":{}}"
  )

  fetch_to_file "$work/meta.html" "$work/meta.code" "https://www.meta.com/legal/" "${BASE_HEADERS[@]}" &
  local pid_meta=$!
  fetch_to_file "$work/fb.html"   "$work/fb.code"   "https://www.facebook.com/business/" "${LANG_HEADERS[@]}" &
  local pid_fb=$!
  fetch_to_file "$work/ig.html"   "$work/ig.code"   "https://www.instagram.com/" "${LANG_HEADERS[@]}" &
  local pid_ig=$!
  fetch_to_file "$work/wa.html"   "$work/wa.code"   "https://www.whatsapp.com/" "${LANG_HEADERS[@]}" &
  local pid_wa=$!
  fetch_to_file "$work/ai.json"   "$work/ai.code"   "https://www.meta.ai/api/graphql" "${AI_HEADERS[@]}" &
  local pid_ai=$!

  wait "$pid_meta" "$pid_fb" "$pid_ig" "$pid_wa" "$pid_ai" 2>/dev/null || true

  local meta_code fb_code ig_code wa_code ai_code
  meta_code=$(cat "$work/meta.code" 2>/dev/null || printf '000')
  fb_code=$(cat "$work/fb.code" 2>/dev/null || printf '000')
  ig_code=$(cat "$work/ig.code" 2>/dev/null || printf '000')
  wa_code=$(cat "$work/wa.code" 2>/dev/null || printf '000')
  ai_code=$(cat "$work/ai.code" 2>/dev/null || printf '000')

  local meta_cc fb_cc ig_cc wa_cc
  meta_cc=$(parse_meta_legal_file "$work/meta.html")
  fb_cc=$(parse_fb_business_file "$work/fb.html")
  ig_cc=$(parse_instagram_file "$work/ig.html")
  wa_cc=$(parse_whatsapp_file "$work/wa.html")
  parse_meta_ai_file "$work/ai.json"
  local ai_state="$META_AI_STATE" ai_detail="$META_AI_DETAIL"

  local -a names=("Meta" "Facebook" "Instagram" "WhatsApp")
  local -a codes=("$meta_cc" "$fb_cc" "$ig_cc" "$wa_cc")
  local -a cn_names=() res_names=() res_ccs=()
  local ok_cnt=0 i nm cc first_cc="" all_same=1 res_same=1 first_res=""

  for i in 0 1 2 3; do
    nm="${names[$i]}"
    cc="${codes[$i]}"
    [[ -z "$cc" ]] && continue
    ((ok_cnt+=1))
    if [[ -z "$first_cc" ]]; then
      first_cc="$cc"
    elif [[ "$cc" != "$first_cc" ]]; then
      all_same=0
    fi

    if [[ "$cc" == "CN" ]]; then
      cn_names+=("$nm")
    elif is_restricted_cc "$cc" && [[ "$cc" != "$REAL_CC" ]]; then
      res_names+=("$nm")
      res_ccs+=("$cc")
      if [[ -z "$first_res" ]]; then
        first_res="$cc"
      elif [[ "$cc" != "$first_res" ]]; then
        res_same=0
      fi
    fi
  done

  # 标题行
  local loc=""
  if [[ "$ip_ok" -eq 1 ]]; then
    loc=$(cc_with_cn "$REAL_CC")
    [[ -n "$REAL_CITY" ]] && loc+=" · ${REAL_CITY}"
    [[ "$VERBOSE" -eq 1 && -n "$REAL_ORG" ]] && loc+=" · ${REAL_ORG}"
  else
    loc="归属未知"
  fi

  printf '\n'
  printf '  %s%s%s  %s%s%s  %s%s%s\n' \
    "$C_BOLD" "$label" "$C_RST" \
    "$C_BCYAN" "${REAL_IP:-未知}" "$C_RST" \
    "$C_DIM" "$loc" "$C_RST"
  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"

  print_row "Meta"      "$meta_cc" "$meta_code" "$work/meta.html"
  print_row "Facebook"  "$fb_cc"   "$fb_code"   "$work/fb.html"
  print_row "Instagram" "$ig_cc"   "$ig_code"   "$work/ig.html"
  print_row "WhatsApp"  "$wa_cc"   "$wa_code"   "$work/wa.html"
  print_meta_ai_row     "$ai_state" "$ai_detail" "$ai_code" "$work/ai.json"

  printf '  %s─────────────────────────────────────────%s\n' "$C_DIM" "$C_RST"

  # 精简结论行
  local rc=0
  if [[ "${#cn_names[@]}" -gt 0 ]]; then
    rc=1
    if [[ "${#cn_names[@]}" -eq "$ok_cnt" ]]; then
      printf '  %s✖ 送中%s  %s%s/4 判定为中国大陆 (CN)%s\n' \
        "$C_BRED" "$C_RST" "$C_DIM" "$ok_cnt" "$C_RST"
    else
      printf '  %s✖ 送中%s  %s%s 判定为中国大陆 (CN)%s\n' \
        "$C_BRED" "$C_RST" "$C_DIM" "$(join_list ' / ' "${cn_names[@]}")" "$C_RST"
    fi
  elif [[ "$ok_cnt" -eq 0 && "$ai_state" == "unknown" ]]; then
    rc=3
    printf '  %s? 失败%s  %s无法读取地区信息%s\n' "$C_BYELLOW" "$C_RST" "$C_DIM" "$C_RST"
  elif [[ "${#res_names[@]}" -gt 0 ]]; then
    rc=2
    if [[ "$res_same" -eq 1 ]]; then
      if [[ "${#res_names[@]}" -eq 1 ]]; then
        printf '  %s✖ 异常%s  %s%s 判定为受限地区 (%s)%s\n' \
          "$C_BRED" "$C_RST" "$C_DIM" "${res_names[0]}" "$(cc_with_cn "$first_res")" "$C_RST"
      else
        printf '  %s✖ 异常%s  %s%s/4 判定为受限地区 (%s)%s\n' \
          "$C_BRED" "$C_RST" "$C_DIM" "${#res_names[@]}" "$(cc_with_cn "$first_res")" "$C_RST"
      fi
    else
      local -a pairs=()
      for i in "${!res_names[@]}"; do
        pairs+=("${res_names[$i]}(${res_ccs[$i]})")
      done
      printf '  %s✖ 异常%s  %s%s 判定为受限地区%s\n' \
        "$C_BRED" "$C_RST" "$C_DIM" "$(join_list ' / ' "${pairs[@]}")" "$C_RST"
    fi
  elif [[ "$all_same" -eq 0 ]]; then
    rc=2
    printf '  %s▲ 偏移%s  %s各平台判定不一致%s\n' "$C_BYELLOW" "$C_RST" "$C_DIM" "$C_RST"
  elif [[ -n "$REAL_CC" && -n "$first_cc" && "$first_cc" != "$REAL_CC" ]]; then
    rc=2
    printf '  %s▲ 偏移%s  %s实际 %s，判定为 %s%s\n' \
      "$C_BYELLOW" "$C_RST" "$C_DIM" "$REAL_CC" "$(cc_with_cn "$first_cc")" "$C_RST"
  elif [[ "$ai_state" == "blocked" ]]; then
    rc=2
    if [[ -n "$first_cc" ]]; then
      printf '  %s▲ 受限%s  %s地区一致 (%s)，但 Meta AI 不可用%s\n' \
        "$C_BYELLOW" "$C_RST" "$C_DIM" "$(cc_with_cn "$first_cc")" "$C_RST"
    else
      printf '  %s▲ 受限%s  %sMeta AI 不可用 (%s)%s\n' \
        "$C_BYELLOW" "$C_RST" "$C_DIM" "$ai_detail" "$C_RST"
    fi
  else
    rc=0
    local ai_note=""
    [[ "$ai_state" == "ok" ]] && ai_note=" · Meta AI 可用"
    printf '  %s✔ 正常%s  %s%s/4 一致 (%s)%s%s\n' \
      "$C_BGREEN" "$C_RST" "$C_DIM" "$ok_cnt" "$(cc_with_cn "$first_cc")" "$ai_note" "$C_RST"
  fi

  return "$rc"
}

merge_rc() {
  local cur="$1" nxt="$2"
  [[ "$nxt" -eq 99 ]] && { printf '%s' "$cur"; return; }
  [[ "$cur" -eq 99 ]] && { printf '%s' "$nxt"; return; }
  if [[ "$cur" -eq 1 || "$nxt" -eq 1 ]]; then printf '1'
  elif [[ "$cur" -eq 2 || "$nxt" -eq 2 ]]; then printf '2'
  elif [[ "$cur" -eq 3 || "$nxt" -eq 3 ]]; then printf '3'
  else printf '0'
  fi
}

TMP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t meta-check)

FINAL_RC=99

if [[ -n "$PROXY" && "$MODE" == "auto" ]]; then
  run_check "Proxy" ""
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

printf '\n'
[[ "$FINAL_RC" -eq 99 ]] && FINAL_RC=3
exit "$FINAL_RC"
