---
name: ai-anchor
version: 2.1.0
description: AI 锚定（ai-anchor）——在 OpenWrt（ImmortalWrt / iStoreOS / LibWrt 等）+ OpenClash 路由器上，把 AI 流量固定到一个静态住宅 IP、国内与 Adobe/Office 直连的完整配置技能。覆盖订阅节点与「服务器:端口:账号:密码」两种线路接入、TUN/fake-ip、规则注入、DNS 防泄漏、Claude 防封清单，以及用 ip.net.coffee/claude 做整链路体检。当用户提到 OpenClash、住宅 IP、AI 走代理、AI 锚定、Claude 防封、给路由器配代理、AI 分流时使用。
---

# OpenClash 静态住宅 IP · AI 分流配置

## 适用场景

用户要把路由器上所有 AI 工具的出口固定成一个静态住宅 IP，同时国内流量和 Adobe / Office 走直连，并尽量降低 Claude / ChatGPT / Gemini 风控概率。

运行环境需要具备 shell / SSH 能力（TRAE、Qoder、Qwen Code、WorkBuddy 等可执行命令的 Agent）。纯聊天客户端不支持本技能，不要接单。

## 输入

只需要一项线路信息，二选一，自己识别，不要让用户再拆一次：

1. 订阅链接：`https://...`
2. 账号密码串，一行：`服务器:端口:账号:密码`
   例：`203.0.113.10:8001:username:password`
   这属于 HTTP / SOCKS5 账号密码型代理，走「账号密码型线路」分支，不要当订阅填。

其余信息（LAN IP、SSH 账号、固件型号、OpenClash 版本、内核版本）自己登上去查，查不到再问。

## 目标

1. AI 出口 100% 固定为同一个住宅 IP，会话期间绝不切换。
2. 国内流量、Adobe 全家桶、Office / 365 直连。
3. 其余未命中流量兜底走住宅 IP（等效“全局”，但不牺牲国内与办公软件直连）。
4. 最大化降低 Claude / ChatGPT / Gemini 封号概率。
5. 交付：改动文件清单、每步校验结果、回滚方法。

## 先判定部署模式：主路由还是旁路由

这一步决定后面“哪些设备走代理”怎么配，配错方向整个方案就是空的。先跑三条命令：

```bash
ip -4 route | grep default           # 默认网关指向谁
uci get network.lan.gateway          # 自己有没有上游网关
uci get dhcp.lan.ignore              # 本机 DHCP 是否关闭（1=关）
```

| 判定 | 主路由 | 旁路由 |
| --- | --- | --- |
| 默认网关 | 指向 `pppoe-wan` 或 wan 口 | 指向另一台内网设备（如 `192.168.31.1`） |
| `network.lan.gateway` | 为空 | 有值，且不等于本机 |
| 谁在拨号 | 本机 | 上游设备 |

### 两种模式的分流逻辑完全不同

| | 主路由（家里的用法） | 旁路由（公司的用法） |
| --- | --- | --- |
| 默认行为 | **所有设备都走代理** | **所有设备都不走代理** |
| 例外怎么加 | 白名单设备在规则里写 `SRC-IP-CIDR,192.168.1.23/32,DIRECT` | 想让谁走代理，就把谁的网关 / DNS 指到这台旁路由 |
| 例外写在哪 | OpenClash 的规则里 | 上游 DHCP 或设备本身的网络设置里，**不在 OpenClash 里** |
| 规则末尾 | `MATCH → 🤖 AI住宅IP` 兜底 | 同样兜底，但只对“已经把网关指过来”的设备生效 |
| 故障影响 | 全家断网 | 只有把网关指过来的设备断网 |

一句话：**主路由是“默认全走，逐个放行直连”；旁路由是“默认都不走，逐个接进来”。** 旁路由上再写设备白名单是没有意义的——没把网关指过来的设备，它的流量根本不经过这台机器，规则一条都不会命中。

### 旁路由的两种接法

同样是旁路由，接入方式不同，结果也不同。先选一种，别混用。

| | DHCP 接管（公司常见） | 手动指向（设备少时用） |
| --- | --- | --- |
| 谁能用上代理 | 所有自动获取 IP 的设备 | 只有手动改过网络设置的设备 |
| 怎么配 | 上游关 DHCP；旁路由开 DHCP，下发 `192.168.31.88` 作为网关和 DNS | 保留上游 DHCP；逐台把网关 + DNS 改成旁路由 IP |
| 影响范围 | 全网；旁路由挂了全员断网 | 只影响改过的那几台 |
| 主要风险 | 与上游双 DHCP 冲突、故障半径大 | 设备续租或换网卡后会悄悄变回直连，必须定期复查 |
| 适合 | 设备多、希望统一管控 | 只有一两台要代理，不想打扰别人 |

两种接法都要在客户端实测一次：

```bash
# 网关是不是旁路由
netstat -rn | grep '^default'        # macOS
route print 0.0.0.0                  # Windows
```

### 旁路由必须确认的六件事

1. **DHCP 只能有一个。** 旁路由接管 DHCP（上游关 DHCP），或上游只把 `option 3/6` 指向旁路由，两种选一种。两边同时开就是双 DHCP，客户端网关随机飘，表现为“有时走代理有时不走”。
2. **没指过来的设备完全不受控。** 它的 AI 流量直接从上游出去，你的规则、DNS、IPv6 关闭全部无效。所以旁路由模式下“谁在用 Claude”这件事必须逐个确认。
3. **IPv6 关不掉全局。** 在旁路由上关 IPv6 只影响它自己；客户端仍会从上游路由器的 RA 拿到全局 IPv6，双栈直连出去，绕过整个代理。要真关掉，必须在上游路由器关 IPv6/RA，或在客户端侧禁用 IPv6。
4. **TUN / fake-ip 只对“以本机为网关”的流量生效**；旁路由自己出网走上游，别在这台机器上再开一个代理客户端，否则就是双入口。
5. **上游如果有自己的代理或 VPN，先确认它没接管 AI 域名**，否则流量在到达旁路由之前就被转走了。
6. **交付时要写清楚故障半径**：旁路由挂了，哪些设备会断网。公司环境这一点必须提前告知使用者。

### 只允许一台设备登录 Claude

同一个网络里只要有第二台设备用同一个账号，出口 IP 再干净也会被判“多设备共用”。做法是**按源 IP 白名单**：只放行指定设备，其余设备访问 AI 域名直接 `REJECT`，从网络层断掉连坐的可能。

前提：给放行的那台设备做 **DHCP 静态租约**，IP 固定下来（例如 `192.168.31.229`），否则重连后租约变了规则就失效。

规则放在 AI 域名规则之前：

```
AND,((SRC-IP-CIDR,192.168.31.229/32),(RULE-SET,ai)),🤖 AI住宅IP
RULE-SET,ai,REJECT
```

如果内核版本不支持逻辑规则（`clash -t` 会直接报错），退回两段式，代价是这台设备的非国内流量也走住宅 IP：

```
SRC-IP-CIDR,192.168.31.229/32,🤖 AI住宅IP
RULE-SET,ai,REJECT
```

验证必须两头都做：

```bash
# 放行设备：应当正常
curl -s -o /dev/null -w '%{http_code}\n' https://claude.ai/login
# 其他设备：应当超时或连接被拒
curl -s --max-time 8 -o /dev/null -w '%{http_code}\n' https://claude.ai/login
```

注意三点：

- `REJECT` 是 fail-closed，同事装 Claude 也会被挡，交付时必须提前告知，别让人以为断网了。
- 这条只管“走旁路由的流量”；手动指向模式里没改网关的设备不经过规则，管不到。
- 手机 / 平板在同一个 WiFi 下同样会被这条规则挡住，这正是想要的效果。

## 加固三件套（v2.0.0）

这三项是把「配置正确」升级成「错了也不会出事」。前两项在路由器上，第三项在用户机器上。

### 1. 启动门禁（fail-closed，默认做）

只体检不阻断，等于把安全性交给用户的自律。门禁的做法是：**关键条件不满足时，主动让 AI 域名解析到黑洞**，而不是让流量悄悄回落到真实 IP。

四个必须同时通过的检查：

| 检查 | 命令 | 不通过的含义 |
| --- | --- | --- |
| 内核在跑 | `pgrep -f '/etc/openclash/clash'` | 代理没起来，流量会直连 |
| TUN 存在 | `ip link show utun \|\| ip link show Meta` | 只有 REDIRECT 或没接管，UDP 会绕过 |
| DNS 劫持在听 | `ss -lnup \| grep 7874` | 终端可能拿到真实 DNS |
| 出口等于锚定 IP | `curl -s --max-time 8 https://ipinfo.io/ip` | 线路被换、节点掉线 |

任一项失败：往 dnsmasq 写 `address=/claude.ai/0.0.0.0` 一类的黑洞条目并重启 dnsmasq，恢复后自动删除。用 `scripts/ai-anchor-gate.sh`：

```bash
# 部署到路由器（cron 每 2 分钟跑一次）
scp scripts/ai-anchor-gate.sh root@192.168.31.88:/usr/bin/
ssh root@192.168.31.88 'chmod +x /usr/bin/ai-anchor-gate.sh && /usr/bin/ai-anchor-gate.sh --check'
ssh root@192.168.31.88 '/usr/bin/ai-anchor-gate.sh --install   # 写入 cron'
```

`--check` 只报告，`--install` 才写 cron；`--uninstall` 删除 cron 与黑洞条目。EXPECT_IP 写在脚本同目录的 `ai-anchor-gate.conf`。

### 2. UDP 默认拒绝（默认做）

节点是否真的转发 UDP，`udp: true` 说了不算，服务端说了算。所以默认策略反过来：**先拒绝，再按实测放行**。

- 无论节点类型，规则里都加一条：`AND,((NETWORK,UDP),(DST-PORT,443)),REJECT`，把 QUIC 强制打回 TCP
- 只有实测确认 UDP 能出住宅 IP 后（`ip.net.coffee/claude` 的 WebRTC 项显示 UDP 出口 = 住宅 IP），才删掉这条，放开 QUIC
- 其余 UDP（DNS 53、NTP 123、Tailscale 41641）保持直连，不要一并拒绝

判断标准很直接：**WebRTC 显示 UDP 出口 ≠ 住宅 IP，就保留 REJECT**。宁可少一个 QUIC，也不要多一个真实 IP。

### 3. 时区与语言跟随出口（默认做）

时区对不上是权重很高的风控信号，而且系统会**自己改回去**（按位置自动设置）。人工设一次不够，要能自动纠偏：

```bash
# 本机执行：按出口 IP 反查时区，写系统时区，关掉自动设置
scripts/claude-timezone-sync.sh --apply
scripts/claude-timezone-sync.sh --check    # 不一致返回 1
```

- 出口国家 → 时区映射内置（US 取 `America/Los_Angeles`、JP 取 `Asia/Tokyo`、SG 取 `Asia/Singapore` 等），城市级再细分
- macOS 同时 `sudo systemsetup -settimezone` 与 `defaults write ... AppleICUForce24HourTime`，并把「自动设置时区」置 0
- 浏览器语言仍需人工：Safari「首选语言」把 `English` 放第一位；Chrome 在 `chrome://settings/languages` 调整
- 建议把 `--check` 接进出口守护的同一套 launchd / cron，出口变化后 5 分钟内自动同步

## 国内直连跑满千兆（v2.1.1，TUN 主路由）

TUN + fake-ip 下，国内域名虽然会被 `rule-set:oc-cn-domain` 还原成真实 IP，但只要 `auto-route` 的默认路由还在，**所有 IPv4 仍会先进 TUN**，再交给 mihomo 用户态转发。表现是：路由器自己测速 700–800 Mbps，内网设备的多线程国内下载只有 150–250 Mbps。

补法是让国内 CIDR 在路由层直接绕过 TUN。前提是 OpenClash 已开启「绕过中国大陆 IP」（`openclash.config.china_ip_route=1`），这样 CN 域名才会返回真实 IP；剩下的一步只是把 CN 网段排除出 TUN 路由。

在 `/etc/openclash/custom/openclash_custom_overwrite.sh` 末尾追加（改前先 `cp -a ... .bak.$(date +%Y%m%d)`）：

```sh
# 国内 IP 段排除出 TUN：局域网访问国内站点直接走 WAN
ruby_edit "$CONFIG_FILE" "[\"tun\"][\"route-exclude-address\"]" \
  "File.read('/etc/openclash/china_ip_route.ipset').scan(%r{(?:[0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}}).uniq"
```

重启 OpenClash 后校验（以 LAN 网段 192.168.100.0/24 为例）：

```bash
# 国内真实 IP：必须走 pppoe-wan / WAN，不能出现 utun
ip route get 202.108.22.5 from 192.168.100.123 iif br-lan
# 国外真实 IP 与 fake-ip：必须走 utun table 2022
ip route get 142.250.66.78 from 192.168.100.123 iif br-lan
ip route get 198.18.0.54  from 192.168.100.123 iif br-lan
```

实测参考（1000/40 Mbps PPPoE，清华镜像）：路由器本机 4 线程 802 Mbps；`netns` 模拟 LAN 有线客户端 8 线程 766 Mbps、单线程 379 Mbps；源站单线程上限约 400–440 Mbps。Wi‑Fi 客户端受空口竞争影响，数值会明显低于有线，不能拿来判断路由器是否还有瓶颈。

注意：

- 列表约 4200 条，重启时 TUN 建路由会多花几秒，属正常。
- 只对「目的地址在 CN 清单里」的流量生效；CN 域名必须已经返回真实 IP（`dig +short 域名 @路由器` 不是 `198.18.x.x`）。
- 用 Tailscale 出口节点时，`100.64.0.0/10` 必须保持直连，别被其他规则重新抓回 TUN。
- 回滚：恢复 `.bak` 文件并重启 OpenClash，TUN 会重新接管全部 IPv4。

## 执行流程

### A. 先采集，不要直接改
- `cat /etc/openclash/config/*.yaml`，看现有 proxy-groups / rules 结构
- 确认运行模式：必须 `fake-ip + TUN`，关闭 REDIRECT 与系统代理，全机只留 TUN 一个入口
- 确认 `/etc/openclash/custom/` 下 4 个文件是否存在：
  `openclash_custom_rules.list`、`openclash_custom_rules_2.list`、`openclash_custom_overwrite.sh`、`openclash_custom_domain_dns_policy.list`
- 记录内核版本：`/etc/openclash/core/clash_meta -v`，要求 mihomo ≥ v1.19
- OpenClash 本身是否 enabled、订阅是否为空、custom 目录是否还是模板——这三项是“配了不生效”的常见原因，先排除

### B. 运行参数
- 填入订阅并「更新配置」，开启订阅转换（convert）
- `store-selected: true`（重启后保持已选节点）
- `ipv6: false`（防 IPv6 绕过代理裸奔）
  - 旁路由额外一步：本机 `ipv6: false` 只关掉自己。客户端仍可能从上游 RA 拿到全局 IPv6 直连，用 `curl -6 https://claude.ai/cdn-cgi/trace` 在客户端实测；能返回地址就说明 IPv6 仍在绕过代理，必须到上游关 RA，或在客户端禁用 IPv6
- `enable_custom_clash_rules=1`
- `router_self_proxy=0`（v2.1.0 必查）：打开时路由器/旁路由会把自己发出的流量再过一次代理，表现为「内网设备正常，路由器自己 curl 出来是机房 IP」，排查时会被误判成规则没生效
- SQM 只做上传整形：下载侧填 `0`，两边都开会走 ifb，反而把延迟放大，Claude 首字响应变慢
- 节点协议优先 vless / vmess 且服务端支持 UDP 转发；不要用 SS / Trojan / Hysteria 顶替（部分实现不转发 UDP，QUIC 会直连暴露真实 IP）
- 打开 TUN 接管 TCP + UDP；「全局模式」开关保持关闭，用兜底规则实现等效全局
- TUN stack 选 gvisor 或 system，开 DNS 劫持；TUN 与系统代理不同时启用
- 订阅里若有多种协议的同类住宅节点，先列出来让用户确认，不要猜

### C. 代理组（写进 openclash_custom_overwrite.sh，订阅更新不覆盖）
- 新建 `🤖 AI住宅IP`，`type: select`，唯一成员 = 静态住宅节点
  - 禁止 fallback / url-test / load-balance / relay
  - 禁止放多个节点（切换 IP 是封号高发点）
- 新建 `🔒 直连白名单`，`type: select`，成员仅 DIRECT
- 订阅自带的 AI 组如果已被规则引用，**就地改它的 `type` 与成员，保持组名不变**；改名要同步规则和 DNS，纯风险无收益
- 注入后立刻 `clash -t -f 生成的配置` 预校验，失败自动回滚

### C-2. 账号密码型线路（HOST:PORT:USER:PASS）
1. 自己解析 server / port / username / password。
2. 探测协议，两条都跑：
   ```
   curl -s --max-time 10 --noproxy '*' -x "http://USER:PASS@HOST:PORT" https://ipinfo.io/json
   curl -s --max-time 10 --noproxy '*' -x "socks5h://USER:PASS@HOST:PORT" https://ipinfo.io/json
   ```
3. 选型：
   - socks5 通 → `type: socks5` + `udp: true`（能接管 QUIC，才谈得上零泄漏）
   - 只有 http 通 → `type: http`，并必须补一条丢 UDP/443 的规则强制回落 TCP：
     `AND,((NETWORK,UDP),(DST-PORT,443)),REJECT`
     否则 QUIC 绕过代理直连，真实 IP 暴露，TUN 开着也没用
4. 注入模板（放 proxies 数组最前面）：
   ```yaml
   {name: "🏠 住宅IP", type: socks5, server: HOST, port: PORT,
    username: USER, password: PASS, udp: true}
   ```
   http 版把 type 换成 http、删掉 udp 字段。
5. 节点名固定 `🏠 住宅IP`，`🤖 AI住宅IP` 组只放它一个。
6. 没有订阅，不需要订阅转换；配完确认在线：
   `curl -s http://127.0.0.1:9090/proxies | grep -A3 '住宅IP'`（看 alive 是否 true）
7. 配之前先查出口归属，命中任一条就停下告诉用户，不要继续配：
   - 国家/地区属于 Claude 不支持地区（中国大陆、香港、俄罗斯、伊朗等）
   - `hosting=true` 或 `proxy=true`（机房/代理标记，不是真住宅）
   ```
   curl -s "http://ip-api.com/json/出口IP?fields=country,city,isp,as,proxy,hosting"
   ```

### D. 规则（写进 openclash_custom_rules.list，置顶，顺序不能乱）
1. 局域网/保留地址 → `DIRECT,no-resolve`
2. 国内 AI 域名 → `DIRECT`（清单见下；必须在 AI 域名规则**之前**，否则会被兜底规则带去住宅 IP）
3. AI 域名 → `🤖 AI住宅IP`（清单见下，必须全量）
4. Adobe 域名 → `DIRECT`
5. Microsoft Office/365 域名 → `DIRECT`
6. `GEOSITE,cn` / `GEOIP,CN` → `DIRECT`
7. `MATCH → 🤖 AI住宅IP`（兜底走住宅 IP，等效“全局”但保留国内直连；漏配的子域、冷门 CDN、桌面客户端都不会直连暴露真实 IP）
8. `AND,((NETWORK,UDP),(DST-PORT,443)),REJECT`（放在兜底之前；QUIC 默认拒绝，实测 UDP 出口 = 住宅 IP 后再删）

### E. DNS
- fake-ip 模式，`fake-ip-filter` 放行局域网与 `*.lan`
- nameserver-policy：
  - `geosite:cn` → `223.5.5.5, 119.29.29.29`
  - `geosite:geolocation-!cn` → `https://1.1.1.1/dns-query`
  - AI 域名 → `https://1.1.1.1/dns-query`（强制代理解析，防 DNS 泄露）
- `proxy-server-nameserver` 单独配置，**必须用 DoH，不能写 UDP 53**（v2.1.0 硬要求）：

  ```yaml
  proxy-server-nameserver:
    - https://223.5.5.5/dns-query
    - https://doh.pub/dns-query
  ```

  原因：OpenClash 的 Dnsmasq DNS 重定向会把内核自己发往 53 端口的查询一起劫持。写成 `223.5.5.5` 这类 UDP 形式时，节点域名会被解析成 fake-ip（`198.18.x.x`），内核拿着假地址去连节点，表现为**全部节点 `context deadline exceeded`、但路由器本身能上网**。这一步不显眼，却是「节点全红」最常见的原因。
- 验证节点解析：`netstat -tn | grep :<节点端口>`，对端必须是真实公网 IP；出现 `198.18.` 就是被 fake-ip 劫持
- fake-ip 生效期间，路由器上 `nslookup` / `dig` 查任何域名都只会返回 `198.18.x.x`，**不能用它判断 DNS 是否正常**。要查真实解析走 DoH：

  ```sh
  curl -s -H 'accept: application/dns-json' 'https://223.5.5.5/resolve?name=example.com&type=A'
  ```
- 关闭“绕过中国大陆 IP”引起的劫持冲突

### F. 内网设备生效
- DHCP 下发 DNS 必须指向路由器自身，不能下发 223.5.5.5，否则终端解析真实 IP 直连，规则形同虚设
- 改完重启 dnsmasq，终端断开重连一次

## AI 域名清单（全量）

anthropic.com, claude.ai, claudeusercontent.com, claude.com, statsig.anthropic.com, api.anthropic.com, console.anthropic.com,
openai.com, chatgpt.com, oaistatic.com, oaiusercontent.com, sora.com,
gemini.google.com, bard.google.com, aistudio.google.com, makersuite.google.com, generativelanguage.googleapis.com, ai.google.dev, deepmind.google, proactivebackend-pa.googleapis.com, alkalimakersuite-pa.clients6.google.com, accounts.google.com, notebooklm.google.com,
x.ai, grok.com, perplexity.ai, poe.com, copilot.microsoft.com, midjourney.com, huggingface.co, cursor.com, cursor.sh, moonshot.ai

（deepseek.com 在国内使用时给 DIRECT。）

**为什么单独列一份国内 AI 直连清单：** 这些域名如果漏掉，会被末尾的 `MATCH` 兜底送去住宅 IP。结果是国内 AI 变慢、每次都绕一圈美国，而且平白给住宅 IP 增加一堆和本人使用习惯无关的访问特征。放在 AI 域名规则**之前**，确保它们永远走直连。

## 国内 AI 直连清单（放在 AI 域名规则之前）

```
deepseek.com, api.deepseek.com, chat.deepseek.com,
moonshot.cn, kimi.com, kimi.moonshot.cn,
tongyi.aliyun.com, dashscope.aliyuncs.com, bailian.console.aliyun.com,
doubao.com, volcengine.com, ark.cn-beijing.volces.com,
yiyan.baidu.com, wenxin.baidu.com, qianfan.baidubce.com,
chatglm.cn, bigmodel.cn, open.bigmodel.cn, zhipuai.cn,
hunyuan.tencent.com, minimax.cn, minimaxi.com, stepfun.com
```

不在清单里的国内 AI 服务，按同样规则补一行即可；判断方法很简单——**服务主体在国内、账号在国内注册、付费走国内渠道，就走直连。**

## Adobe 直连清单

adobe.com, adobelogin.com, adobe.io, adobecc.com, adobeccs.com, cctype.com, assets.adobe.com, photoshop.com, creativecloud.adobe.com, acrobat.adobe.com, licensing.adobe.com

## Office / Microsoft 直连清单

office.com, office365.com, microsoft.com, microsoftonline.com, live.com, outlook.com, sharepoint.com, onedrive.com, msftconnecttest.com, windowsupdate.com, microsoftstore.com

## 防封清单（逐条打勾）

1. 单出口：AI 组只有一个住宅节点，select 固定，禁止自动切换。
2. 单入口：TUN 与系统代理不同时开。
3. 无 IPv6 泄漏。
4. 无 DNS 泄漏：AI 域名经代理或远端 DoH 解析，IP 规则加 `no-resolve`。
5. 无 QUIC 旁路：节点必须 vless/vmess 且支持 UDP，TUN 接管 UDP。
6. 时区/语言与住宅 IP 归属地一致（设备端单独设置，关掉自动设置）。
7. 指纹稳定：不频繁换 UA、不频繁清指纹、不同时开多个浏览器配置。
8. 指纹一致：字体、屏幕分辨率、时区、语言跟着出口地区走；出差回来别让系统自己改回去。
9. 设备与账号：同一台设备不登录多个账号，同一账号不在多设备多 IP 同时在线——平台按「设备指纹 + 账号」做关联，换号不换设备等于换名不换人。
10. 账号面信息：绑定手机号、支付方式、邮箱地区与出口地区一致。
11. 会话期间不切节点：`store-selected` 生效，重启后仍是同一节点。
12. 规则命中校验：`clash -t` + OpenClash 日志确认 AI 请求命中 `🤖 AI住宅IP`。
13. 所有改动文件先备份 `.bak.<日期>`。
14. 整链路体检：用 `https://ip.net.coffee/claude/` 实测。
15. 浏览器层：用 noleaker（时区/语言跟随出口，拦 WebRTC、DNS、QUIC 泄漏）。
16. 系统层：出口守护，出口 ≠ 锚定 IP 时杀 Claude 进程 + 阻断，见 `references/guard-design.md`。
17. 失败即断开：门禁四项任一不通过，AI 域名解析到黑洞，不允许回落直连（`scripts/ai-anchor-gate.sh`）。
18. UDP 默认拒绝：QUIC 先 `REJECT`，实测 UDP 出口等于住宅 IP 后才放开。
19. 时区自动纠偏：出口变化后自动把系统时区改回 IP 归属地，不依赖人工（`scripts/claude-timezone-sync.sh`）。
20. 边界声明：以上只降低概率，不承诺账号一定不被限制；交付时如实告知。
21. 节点解析走 DoH：`proxy-server-nameserver` 为 `https://`，`netstat` 看节点端口对端不是 `198.18.x.x`。
22. 出口节点三件套：控制台已批准 + key expiry 已关 + 客户端 `ipinfo.io/ip` 等于住宅 IP。
23. 换环境重测：设备换网络或寄给异地用户后，在新网络里重跑一次完整体检，不沿用旧结果。

## 自测（必须真跑，贴输出）

1. 出口一致性：
   ```
   curl -s --max-time 10 https://ipinfo.io/json
   curl -s --max-time 10 https://claude.ai/cdn-cgi/trace | grep ip=
   curl -s --max-time 10 https://chatgpt.com/cdn-cgi/trace | grep ip=
   ```
   两者必须是同一 IP。账号密码型线路还要贴：协议探测结果、出口 IP、国家/城市、proxy / hosting 标记。
2. 可用性：`claude.ai`、`gemini.google.com`、`adobe.com`、`office.com` 各返回 200，记录耗时。
3. IP 风险体检（浏览器打开并截图）`https://ip.net.coffee/claude/`：
   - Trust Score ≥ 70（< 50 不合格）
   - IP 属性为「住宅 / ISP / 原生」，不是「机房 / 数据中心」
   - VPN / 代理 / Tor / 机器人 / 滥用记录 均为「无」
   - DNS 未泄露，DNS 出口 IP 与 Claude 出口 IP 同地区
   - WebRTC / UDP 未泄露，UDP 出口 IP 与出口 IP 一致
   - 时区、语言与 IP 归属地一致
   - 中国出口 IPv4、Cloudflare 出口 IP、Claude 出口 IP 三者一致
   - 是否独享：服务商有没有明确写 dedicated；共享住宅池里前手的使用记录会算在你头上
   - 历史信誉：`scamalytics` / `ipqualityscore` 免费查询，fraud score 越低越好，出现「高风险 / 滥用」直接换 IP
   - rDNS / ASN：反查应指向住宅 ISP，而不是伪装成住宅段的机房
   任一不达标先定位（DNS / UDP / 规则未命中），修完复测，不要直接交差。
4. 规则命中：看 OpenClash 运行日志，确认走的是 `🤖 AI住宅IP` / `DIRECT`。
5. 持久化：重启 OpenClash（不是整机），重跑 1–3，结果不变。
6. 最后输出表格：项目 / 做法 / 校验结果 / 回滚命令。

## 配置完成后必须核对（验收清单）

上一节是「跑什么命令」，这一节是「怎么判定它真的成了」。逐项过，任何一项不过都不算交付。

| # | 检查项 | 通过标准 |
| --- | --- | --- |
| 1 | 改动落在哪一层 | 组 / 规则 / DNS 全在 `/etc/openclash/custom/`；点一次「更新配置」后重新核对仍然生效。改订阅源 `config/<name>.yaml` 的一律不算通过 |
| 2 | 出口归属 | 报告里必须有 `country / isp / as / proxy / hosting` 五个字段；地区在 Claude 支持范围内，`proxy` 与 `hosting` 均为 `false` |
| 3 | 三方一致 | `ipinfo.io/ip` = `claude.ai/cdn-cgi/trace` = `chatgpt.com/cdn-cgi/trace`，三个字符串完全相同 |
| 4 | 兜底规则 | 规则最后一条是 `MATCH → AI 住宅组`；兜底是 DIRECT 或被删等于把漏网流量打回真实 IP |
| 5 | 规则总量 | 至少 70 条（AI 33 + Adobe 11 + Office 12 + 内网 12 + geosite 2 + UDP 1 + MATCH 1）；明显偏少说明清单被截断 |
| 6 | Adobe / Office 全量 | Adobe 11 条（含 `adobelogin` / `creativecloud` / `acrobat` / `licensing`）、Office 12 条（含 `microsoftonline` / `msftconnecttest` / `windowsupdate` / `microsoftstore`） |
| 7 | AI 域名 DNS | 每条 AI 域名显式指定远端 DoH，不依赖 `geosite:geolocation-!cn` 归类（geosite 版本不同、子域未必收录） |
| 8 | 端口收敛 | 只剩面板 9090、DNS 7874、TUN；`http / socks / redir / tproxy / mixed` 全为 0 |
| 9 | QUIC 拦截持久化 | 规则写在 `/etc/nftables.d/` 或 `uci firewall`；重启后 `nft list ruleset` 里仍在。临时 `nft add` 不算 |
| 10 | 回滚可用 | 备份文件路径与恢复命令里的路径一致；关掉几个端口就恢复几个；改配置**前**先空跑一遍 `cp` 确认源文件存在 |
| 11 | IP 静默变化有感知 | `select` 单节点不会换 IP，但服务商换 IP 也不会断流；装了出口守护且 `EXPECT_IP` = 锚定 IP，`--check` 返回 0 |
| 12 | 体检截图 | `ip.net.coffee/claude` 的实测截图，不接受「应该仍是全绿」 |
| 13 | IP 是否干净 | 独享住宅段（非共享池）；scamalytics / ipqualityscore 无高风险或滥用标记；rDNS 指向住宅 ISP |
| 14 | 本机体检 | 在用户机器上跑 `scripts/claude-risk-audit.sh`，FAIL 项清零，或逐条说明为什么不影响 |
| 15 | 门禁 fail-closed | 故意停掉 OpenClash，AI 域名在 2 分钟内解析到 0.0.0.0；恢复后自动解除。只报告不阻断不算通过 |
| 16 | UDP 默认拒绝 | `AND,((NETWORK,UDP),(DST-PORT,443)),REJECT` 在规则里；WebRTC 项显示 UDP 出口 = 住宅 IP 才允许删除 |
| 17 | 时区自动纠偏 | `scripts/claude-timezone-sync.sh --check` 返回 0；把 `EXPECT_TZ` 改错时返回 1 |

### 交付报告的红线

- 禁止用「应该」「理论上」「大概率」描述验证结果；跑过就贴完整输出，没跑就明写没跑
- 「原状态」与「现在」两列要对得上，数量自洽（说 6 处就列 6 行，⚠ 也算一处）
- 备份路径、恢复路径、文件权限三者在报告里必须一致，回滚命令要先自己验证一次文件存在
- `clash -t` 只接受退出码 `0`，不接受「只剩下 -t 模式对 UI 路径的误报」这种说法
- 说「QUIC 绕不过去」必须附 UDP 出口实测：`udp: true` 只是允许，不代表服务端真的转发

## 交付

### 1. 给用户的使用说明（必须给，不能省略）

读 `references/claude-usage.md`，整理成中文交给用户。核心观点必须保留：

- **Claude 只认出口 IP，不认你在哪**。换网络不致命，出口变了才致命。
- 台式机：有线优先；有无线网卡就关掉，避免开机自动连手机热点。
- 笔记本：外出先跑出口校验，没代理就不要开 Claude，也不要用手机 App 登同一账号。
- 手机：不要用移动网络直接登录同一账号。
- 开机顺序：先代理、后浏览器。
- 时区 / 语言关闭「自动设置」，避免出差后与 IP 不一致。
- 出事第一件事：查出口 IP 是否还是锚定的那个。
- 家和公司两处用：不要一边一个出口，优先让笔记本回连家里（Tailscale exit node），两处共用同一个住宅 IP。细节见 `references/claude-usage.md` 第十节。

### 2. 网络隔离加固（问用户是否执行）

读 `references/network-isolation.md`，按平台给命令。至少做两件事：

- 生成「出口守卫」脚本（需要用户提供锚定 IP），并当场验证：关代理必须报异常，开代理必须通过。
- 能接网线的台式机关闭无线网卡；只能靠 Wi-Fi 的台式机不要关，改为把陌生热点设为手动连接。
- 笔记本把陌生 WiFi 改为手动连接。

约束：不要擅自删除用户的 WiFi 配置，先列出来让用户勾选；不要关掉用户正在使用的那张网卡。

### 3. 出口守护（可选，推荐）

读 `references/guard-design.md`。用户同意后：

- 复制 `scripts/claude-guard.sh` 到本机，配置 `~/.config/claude-guard/config`，`EXPECT_IP` 用当前锚定 IP
- 顺序：`--check` → `--watch --dry-run` → `--install`
- 必须现场验证两次：把 `EXPECT_IP` 改错时返回 1，改回时返回 0
- Windows 用 `scripts/claude-guard.ps1`，支持 `-Check / -Watch / -DryRun / -Install / -Uninstall`，**不支持 hosts 阻断**（`BLOCK_HOSTS` 忽略），杀进程只覆盖桌面客户端，浏览器里的 claude.ai 管不到
  - 已在 Windows 11 24H2 + PowerShell 5.1 实机跑通；`.ps1` 必须保存为 **UTF-8 with BOM**，否则中文系统上 5.1 按 GBK 解析中文注释会直接语法报错
  - 通过 SSH 远程测杀进程时，GUI 程序（如 notepad）在非交互会话里起不来，用 `ping -t 127.0.0.1` 之类常驻进程代替，`APP_NAME` 改成对应名字

### 4. 路由器白名单（可选，先问，不要默认做）

先问一句：「这个网络会不会有别人连，而且也用 Claude？」

- 不会（一个人住、只有一台设备用 Claude）→ 跳过，不要加任何限制
- 会 → 只隔离 Claude，Gemini / GPT / Office 一律不动
  做法见 `references/guard-design.md` 第八节：静态 DHCP 绑定 MAC → 固定 IP，白名单设备走 `🤖 AI住宅IP`，其余设备的 `claude.ai` / `anthropic.com` 走 `REJECT`

## Tailscale 出口节点（异地设备借道同一个出口）

场景：路由器放在 A 地（挂着住宅线路），人带着笔记本 / 手机在 B 地。让 B 地的设备把流量送回 A 地的路由器，再走同一条住宅线路出去——Claude 看到的永远是同一个 IP。

### 1. 路由器侧

```sh
tailscale up --advertise-exit-node --accept-routes=false
tailscale status | head -3        # 记下本机 100.x 地址
```

防火墙必须给 `tailscale0` 单开一个 zone（以 OpenWrt 的 `/etc/config/firewall` 为例）：device = `tailscale0`，`input` / `forward` / `output` 均 `ACCEPT`，`masq=1`，forwarding 补 `tailscale→wan`、`tailscale→lan`、`lan→tailscale`，然后 `/etc/init.d/firewall restart`。

- `masq=1` 不能省：出口节点收到的是 `100.x` 源地址，不做 SNAT 出去没人认。Tailscale 自带 `ts-postrouting` 会补 SNAT，但 OpenWrt 上常被自己的防火墙规则覆盖，`masq=1` 是兜底。
- `100.64.0.0/10` 必须直连，不能被 OpenClash 抓进 TUN；否则「回程流量又进一层代理」，表现为连得上但没网。
- 出口节点流量落地后按常规规则分流：AI 域名 → 住宅节点，国内 → DIRECT。**不需要为 Tailscale 单独写规则**，只要保证 CGNAT 段直连。

### 2. 控制台（只做一半等于没做）

登录 Tailscale 管理后台 → Machines → 找到这台路由器 → `...` → **Edit route settings** → 勾选 **Use as exit node** → Save。

- 未批准时 `tailscale status` 里这台机器是 `ExitNodeOption=false`，客户端 `--exit-node=` 会直接报错。
- 同一页面把 **Disable key expiry** 打开，否则 180 天后设备自动下线，人不在现场只能干瞪眼。
- 设备要交给别人用：用 **Users → Invite** 发邀请，让对方用自己的账号登录；只想共享这一台机器用 **Share**，不要交主账号密码。

### 3. 客户端（使用者那台电脑）

```sh
tailscale up --exit-node=<路由器主机名或100.x> --exit-node-allow-lan-access
curl -s --max-time 10 https://ipinfo.io/ip        # 必须等于住宅 IP
```

- `--exit-node-allow-lan-access`：不加的话，连 A 地局域网里的打印机 / NAS 也会被绕出去。
- GUI 客户端：菜单栏 / 托盘 → Exit nodes → 选那台路由器，效果相同。
- 选完后**所有流量**都会绕回 A 地，国内网站会多一跳；这是预期的，分流由 A 地路由器负责。
- 外出前先确认 `ipinfo.io/ip` 已经是住宅 IP，出口没变不要开 Claude。

### 4. 常见故障

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 选了出口节点，`ipinfo` 还是本地 IP | 控制台没批准 exit node | Edit route settings 勾选 |
| 连上但完全没网 | `100.64.0.0/10` 被 TUN 抓走 / zone 没 masq | 加直连、zone 开 masq |
| 能上网但 Claude 打不开 | 落地流量没进 OpenClash 分流 | 看 OpenClash 日志是否命中 `🤖 AI住宅IP` |
| 出口是 A 地宽带 IP，不是住宅 IP | 规则未命中 / `router_self_proxy=1` | 查日志与内核出站设置 |
| 用几天后自动掉线 | key expiry 没关 | 控制台 Disable key expiry |

## 新设备部署（iStoreOS / GL-MT3000 等 OpenWrt 21.02）

从裸机到能跑本方案，有三处必踩的坑，按顺序处理能省一半时间。

### 1. 软件源：CERNET 镜像会 302

国内默认源对 `Packages.gz` 返回 302，`opkg` 不跟随，表现为 `opkg update` 一路 404 或列表为空。换官方源（以 21.02.4 / aarch64_cortex-a53 为例），base / luci / packages / routing / telephony 五个都要换，另加内核相关包的 target 源 `targets/mediatek/filogic/packages`。`luci-app-openclash` 依赖 `ruby` / `ruby-yaml`，缺了先补 ruby 再装 LuCI 应用。

### 2. 内核要手动放

opkg 装完只有壳，没有 mihomo 内核：

```sh
wget -O /tmp/clash.tar.gz https://github.com/vernesong/OpenClash/raw/core/master/meta/clash-linux-arm64.tar.gz
tar -xzf /tmp/clash.tar.gz -C /tmp && mv /tmp/clash /etc/openclash/core/clash_meta
chmod +x /etc/openclash/core/clash_meta && /etc/openclash/core/clash_meta -v
```

### 3. Tailscale 用官方包

opkg 源里的 tailscale（1.24.x）太旧，`--advertise-exit-node` 等参数与新版控制台不匹配。换官方静态包，**保留 opkg 装的 init 脚本**：

```sh
wget -O /tmp/ts.tgz https://pkgs.tailscale.com/stable/tailscale_latest_arm64.tgz
tar -xzf /tmp/ts.tgz -C /tmp && cp /tmp/tailscale_*/tailscale* /usr/sbin/
/etc/init.d/tailscale restart && tailscale version
```

空间紧张（16MB flash）时先删 `/usr/share/openclash/ui/zashboard`，不影响分流。

### 4. 部署后的最小验收

```sh
/etc/openclash/core/clash_meta -t -f /etc/openclash/config/<name>.yaml   # 退出码 0
ip link show utun || ip link show Meta                                    # TUN 在
curl -s https://ipinfo.io/ip                                              # 等于住宅 IP
tailscale status | head -3                                                # 已入网
```

## 排障：节点全部超时（context deadline exceeded）

先分清是「节点坏了」还是「DNS 把节点解析坏了」：

```sh
netstat -tn | grep :<节点端口>      # 看内核实际连的对端
```

- 对端是 `198.18.x.x` → fake-ip 劫持，按 E 节把 `proxy-server-nameserver` 改成 DoH，重启 OpenClash
- 对端是真实公网 IP，但仍超时 → 线路、账号或并发限制，继续往下查

**停 OpenClash 对照**：`/etc/init.d/openclash stop` 后直接 `curl -x` 走线路，能通说明是 OpenClash 侧（DNS / 规则 / 防火墙），不能通说明是线路或上游。查完 `start` 回来。

**服务商并发与 CGNAT**：多数住宅线路限 2 台设备同时在线，第三台会把前一台挤掉，表现为「刚才还好好的，突然全红」。这类线路常在 CGNAT 后面，出口 IP 可能隔几天变一次，属服务商侧行为；发现 IP 变了，重跑体检并更新 `EXPECT_IP`。

**`curl https://claude.ai/` 返回 403 不代表 IP 有问题**：Claude 会直接拒绝 curl 的 UA。判断出口看这个：

```sh
curl -s https://claude.ai/cdn-cgi/trace | grep -E 'ip=|loc='
```

返回 `loc=US` 且 `ip=` 是住宅 IP 就正常。

## 排障：改了不生效（自定义脚本被旧配置写回）

`custom/` 目录会被「更新配置」和每次启动反复执行，残留的早期调试规则会造成**改了 N 遍还是老样子**：

```sh
grep -rn "redirect\|iptables\|nft\|dnsmasq" /etc/openclash/custom/
```

重点审计四个文件：`openclash_custom_rules.list`、`openclash_custom_rules_2.list`、`openclash_custom_overwrite.sh`、`openclash_custom_firewall_rules.sh`。典型症状是某台设备被一条早该删除的 `REDIRECT` 指向已关闭的端口，表现为「只有这台设备没网」。原则：**每条自定义 iptables/nft 规则都要说得清对应哪个需求，说不出来的删掉**。

## 排障：测试结果可信吗（双重上游）

路由器挂在另一台已开代理的路由器后面时，链路是：被测设备 → 本机 OpenClash → 上游代理 → 住宅线路 → 出口 IP。结论分三层看：

- **「Claude 看到什么」可信。** 决定出口的是最后一跳住宅线路，上游多一跳不改变这个 IP，`claude.ai/cdn-cgi/trace` 的 `ip=` 依然有效。
- **「快不快、稳不稳」不可信。** 延迟、丢包、TLS 握手都被上游污染，测出来只能当下限。
- **「有没有泄漏」要小心。** 上游若自己劫走 DNS / UDP，本机测出的「不泄漏」可能只是上游替你兜住了；换到干净网络必须重测。

所以换环境后（尤其是把设备寄给异地用户之后）**必须在新网络里重跑一次体检**，不要在旧环境结果上交差。

## 排障：HTTPS 握手慢 / 上传卡住（PPPoE MTU 黑洞）

**什么时候查这一条**：TCP 能连上、但网页转圈，上传到抖音/B站创作者中心极慢，换节点也没用，连国内直连站点一样慢。

**诊断（三行就能确认）**

```sh
uci get network.wan.proto                       # 输出 pppoe 就要留意
cat /sys/class/net/pppoe-wan/mtu                # 1492
iptables -t mangle -S 2>/dev/null | grep -i tcpmss   # 空 = 没有钳制
```

再用握手耗时确认：

```sh
for h in www.baidu.com tos-d-x-hl.douyin.com; do
  echo -n "$h: "
  curl -o /dev/null -s -w "conn=%{time_connect}s tls=%{time_appconnect}s\n" --max-time 15 "https://$h/"
done
```

`conn` 几毫秒、`tls` 5～13 秒，就是典型的大包被丢 + TCP 退避重传。原因是 PPPoE 的 MTU 只有 1492，而 TLS 证书、上传数据块都是大包，路径上没有 MSS 钳制就会静默丢弃；OpenClash 的 TUN 默认 MTU 是 9000，更容易触发。

**修复**

```sh
sh scripts/mss-clamp.sh          # 自动找 pppoe 接口，转发 + 本地出站都钳制
```

**注意别只钳 FORWARD**：代理内核（mihomo）连节点是自己发起的 TCP，走 `OUTPUT` 链。只钳转发会得到「直连正常、走代理忽快忽慢」的半好状态，上传尤其明显（传到 90% 卡住）。脚本已经两处都补，验证：

```sh
nft list chain ip mangle OUTPUT | grep maxseg      # 本地出站
nft list chain ip mangle FORWARD | grep maxseg     # 转发
```

持久化两处（否则重启或 OpenClash 重启后会丢）：

```sh
# 1) 开机
sed -i "s#^exit 0#/etc/mss-clamp.sh\nexit 0#" /etc/rc.local

# 2) OpenClash 启动时补回
echo "/etc/mss-clamp.sh" >> /etc/openclash/custom/openclash_custom_firewall_rules.sh
```

修好后同一批域名 TLS 应在 0.2 秒内。这个改动作用于所有 TCP，包括走代理的 Claude 流量——是正向影响，修复前 Claude 的 TLS 握手同样要卡好几秒。

## 禁止事项

- 不用 fallback / url-test 承载 AI 流量
- 不把域名硬编码进 proxy-groups 的 proxies 列表（订阅更新会失效）
- 未做 `clash -t` 预校验不重启 OpenClash（会全内网断网）
- 不改订阅本身 YAML，全部走 `custom/` 覆盖
- 找不到住宅节点时停下来问，不拿普通节点顶替
