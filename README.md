# meta-geo-check

轻量、零依赖的 Shell 脚本，通过并发检测 **Meta 全家桶 4 个公开端点（Meta 官网 / Facebook / Instagram / WhatsApp）**，快速判断 VPS 或代理出口 IP 是否被判定为「送中（CN）」或误判到伊朗、俄罗斯等受限地区。

## 一键运行

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh)
```

常用参数：

```bash
# 仅检测 IPv4 / IPv6
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -4
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -6

# 通过代理检测
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -x socks5h://127.0.0.1:7890

# 多 IP VPS 指定出口网卡或源 IP
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -I eth0

# 查看调试信息（显示 HTTP 状态码）
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -v
```

## 终端效果

```text
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Meta 送中检测  ·  v1.2  ·  IPv4 / IPv6 双栈
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  ● IPv4  103.254.63.126
  │ 实际位置    加拿大 (CA) · Toronto  (AS401665 HostBilby Inc.)
  │ Meta 官网   加拿大 (CA)  ✔ 与实际位置一致
  │ Facebook    加拿大 (CA)  ✔ 与实际位置一致
  │ Instagram   伊朗 (IR)  ✖ 误判为受限地区
  │ WhatsApp    加拿大 (CA)  ✔ 与实际位置一致
  └ 检测结论    ✖ 误判为受限地区  Instagram→伊朗 (IR)

  ○ IPv6  当前机器无公网 IPv6，已跳过

──────────────────────────────────────────────────────
  检测完成  ·  耗时 1s  ·  四源: Meta / FB / IG / WA  ·  2026-12-25 13:50:00
```

## 检测原理

1. **Meta 全家桶四源并发校验**（无需浏览器或无头内核，单次约 1–2 秒完成）：
   - `https://www.meta.com/legal/` → `DollyLocalizationConfig.country`（不带 `Accept-Language`，避免语言偏好干扰）
   - `https://www.facebook.com/business/` → `"country":"XX","salesRegion"`（Facebook 商业/广告体系归属）
   - `https://www.instagram.com/` → `PolarisSiteData.country_code`
   - `https://www.whatsapp.com/` → `ipCountry:"XX"`
2. **受限地区识别**：除「送中（`CN`）」外，同步标红提示被误判到伊朗（`IR`）、俄罗斯（`RU`）、朝鲜（`KP`）、叙利亚（`SY`）、古巴（`CU`）等受限地区的情况。
3. **双栈独立检测**：默认分别检测 IPv4 与 IPv6（无 IPv6 连通性自动跳过），避免单栈正常掩盖另一栈送中。
4. **多源真实归属回退**：依次尝试 `ipinfo.io` → `api.ip.sb` → `ifconfig.co` → `cloudflare trace`，无需安装 `jq`。

## 参数与退出码

| 参数 | 说明 |
| --- | --- |
| `-4, --ipv4` | 仅检测 IPv4 |
| `-6, --ipv6` | 仅检测 IPv6 |
| `-x, --proxy <URL>` | 指定代理（支持 `http://` / `socks5h://` 等） |
| `-I, --interface <NAME>` | 绑定出口网卡或源 IP |
| `-t, --timeout <SEC>` | 单次请求超时秒数（默认 `15`） |
| `-v, --verbose` | 显示详细调试信息（如 HTTP 状态码） |
| `--no-color` | 关闭彩色输出 |
| `-h, --help` | 显示帮助信息 |

| 退出码 | 含义 |
| :---: | --- |
| `0` | 正常（未送中且与实际位置一致） |
| `1` | 已送中（任意端点判定为 `CN`） |
| `2` | 地区异常（地区偏移 / 多端不一致 / 误判为受限地区） |
| `3` | 检测失败（网络不通或被风控拦截） |

## License

[MIT](./LICENSE)
