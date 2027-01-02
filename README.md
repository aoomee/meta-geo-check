# meta-geo-check

轻量、零依赖的 Shell 工具集：
- `meta-check.sh`：并发检测 **Meta / Facebook / Instagram / WhatsApp / Meta AI** 五个公开端点，判断 VPS 或代理出口 IP 是否被「送中（CN）」、误判受限地区或无法使用 Meta AI。
- `ipv6.sh`：当 VPS 出现 IPv4 干净但 IPv6 送中时，一键安全关闭 / 恢复外网 IPv6（重启持久化 + 防 SSH 自锁 + 默认保留 `lo` 回环）。

## 一、Meta 送中检测

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh)
```

常用参数：

```bash
# 仅测 IPv4 / IPv6
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -4
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -6

# 走代理 / 指定网卡 / 查看详细状态码
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -x socks5h://127.0.0.1:7890
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -I eth0
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/meta-check.sh) -v
```

效果示例：

```text
  IPv4  104.28.12.34  US 美国 · Irvine
  ─────────────────────────────────────────
  Meta       ✔  US  美国
  Facebook   ✔  US  美国
  Instagram  ✔  US  美国
  WhatsApp   ✔  US  美国
  Meta AI    ✔  OK  可用 (ROW)
  ─────────────────────────────────────────
  ✔ 正常  4/4 一致 (US 美国) · Meta AI 可用
```

| 平台 | 接口 | 字段 |
| --- | --- | --- |
| Meta | `meta.com/legal/` | `DollyLocalizationConfig.country` |
| Facebook | `facebook.com/business/` | `country` (`salesRegion`) |
| Instagram | `instagram.com/` | `PolarisSiteData.country_code` |
| WhatsApp | `whatsapp.com/` | `ipCountry` |
| Meta AI | `meta.ai/api/graphql` | `tosRegion` / `cause` |

退出码：`0` 正常 · `1` 送中（CN） · `2` 受限/偏移/不一致 · `3` 检测失败

## 二、一键关闭 / 恢复 IPv6

IPv4 正常但 IPv6 送中时，可直接关闭外网 IPv6（默认保留 `lo` 回环避免 Nginx / Docker / Xray 报错，且自动配置 `sysctl.d + systemd` 防止 Netplan 重启还原）：

```bash
# 一键关闭外网 IPv6（立即生效 + 重启持久）
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/ipv6.sh) off

# 查看当前状态
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/ipv6.sh)

# 后悔了一键恢复 IPv6
bash <(curl -fsSL https://raw.githubusercontent.com/aoomee/meta-geo-check/main/ipv6.sh) on
```

## License

[MIT](./LICENSE)
