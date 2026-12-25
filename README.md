# meta-geo-check

轻量、零依赖的 Shell 脚本，用于检测 VPS 或代理出口 IP 是否被 Meta（Facebook / Instagram / Meta AI）判定为「送中（CN）」。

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
```

## 终端效果

```text
╭──────────────────────────────────────────────────────╮
│  META GEO CHECK  ·  v1.0  Dual-Stack                 │
╰──────────────────────────────────────────────────────╯

  ● IPv4  104.28.12.34
  │ 真实归属    US (美国) · Los Angeles  (AS13335 Cloudflare)
  │ Meta 官网   US (美国)  · HTTP 200
  │ Instagram   US (美国)  · HTTP 200
  └ 判定结果    [PASS] 未送中 · 判定 US (美国)，与真实归属一致

  ● IPv6  2606:4700::1234
  │ 真实归属    US (美国) · Los Angeles  (AS13335 Cloudflare)
  │ Meta 官网   CN (中国大陆)  · HTTP 200
  │ Instagram   CN (中国大陆)  · HTTP 200
  └ 判定结果    [CN] 已送中 · Meta 判定为中国大陆

────────────────────────────────────────────────────────
  2026-12-25 13:25:44  ·  耗时 1s  ·  双源: meta.com + instagram.com
```

> 交互式彩色终端中状态标签会显示为绿 / 红 / 黄 / 灰色块徽章；管道或日志重定向（或传 `--no-color`）时自动切换为纯文本 `[PASS]` / `[CN]` 格式。

## 检测原理

1. **双源交叉校验**：同时请求 Meta 旗下两个公开端点（携带完整浏览器 `Sec-Fetch-*` 头）提取内部 GeoIP 国家代码：
   - `https://www.meta.com/legal/` → `DollyLocalizationConfig.country`
   - `https://www.instagram.com/` → `PolarisSiteData.country_code`
2. **双栈独立检测**：默认分别测试 IPv4 与 IPv6（无 IPv6 连通性自动跳过），避免单栈正常掩盖另一栈送中的问题。
3. **多源真实归属回退**：依次尝试 `ipinfo.io` → `api.ip.sb` → `ifconfig.co` → `cloudflare trace`，无需安装 `jq`。

## 参数与退出码

| 参数 | 说明 |
| --- | --- |
| `-4, --ipv4` | 仅检测 IPv4 |
| `-6, --ipv6` | 仅检测 IPv6 |
| `-x, --proxy <URL>` | 指定代理（支持 `http://` / `socks5h://` 等） |
| `-I, --interface <NAME>` | 绑定出口网卡或源 IP |
| `-t, --timeout <SEC>` | 单次请求超时秒数（默认 `15`） |
| `--no-color` | 关闭彩色输出 |
| `-h, --help` | 显示帮助信息 |

| 退出码 | 含义 |
| :---: | --- |
| `0` | 正常（未送中且与真实 IP 归属一致） |
| `1` | 已送中（Meta 或 Instagram 判定为 `CN`） |
| `2` | 地区偏移 / 双源分裂（存在风控或送中风险） |
| `3` | 检测失败（网络不通或被风控拦截） |

## License

[MIT](./LICENSE)
