# meta-geo-check

轻量、零依赖的 Shell 脚本，并发检测 **Meta / Facebook / Instagram / WhatsApp** 四个公开端点，判断 VPS 或代理出口 IP 是否被「送中（CN）」或误判到受限地区。

## 一键运行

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

## 终端效果

```text
  IPv4  103.254.63.126  CA 加拿大 · Toronto
  ─────────────────────────────────────────
  Meta       ✔  CA  加拿大
  Facebook   ✖  IR  伊朗 · 受限
  Instagram  ✖  IR  伊朗 · 受限
  WhatsApp   ✖  IR  伊朗 · 受限
  ─────────────────────────────────────────
  ✖ 异常  3/4 判定为受限地区 (IR 伊朗)
```

## 检测源

| 平台 | 接口 | 字段 |
| --- | --- | --- |
| Meta | `meta.com/legal/` | `DollyLocalizationConfig.country` |
| Facebook | `facebook.com/business/` | `country` (`salesRegion`) |
| Instagram | `instagram.com/` | `PolarisSiteData.country_code` |
| WhatsApp | `whatsapp.com/` | `ipCountry` |

## 退出码

`0` 正常 · `1` 送中（CN） · `2` 受限/偏移/不一致 · `3` 检测失败

## License

[MIT](./LICENSE)
