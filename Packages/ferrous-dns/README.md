# ferrous-dns —— OpenWrt 预装包（TuffStack CI）

[Rust 实现的 DNS 服务 + 全网去广告](https://github.com/ferrous-networking/ferrous-dns)，
对标 AdGuard Home / Pi-hole。本包把上游 release 的 **musl 静态二进制**（aarch64 / x86_64）
直接打进固件，开箱即用，无任何运行时依赖。

## 开箱行为

| 项 | 值 |
| --- | --- |
| DNS 监听 | `53`（UDP/TCP，双栈 `bind_address = "auto"`） |
| Web 管理台 | `http://<路由器IP>:8080`，LAN 直开，无需改防火墙 |
| 首次打开 | 出现初始化向导（创建管理员账号），创建后即进入仪表盘 |
| dnsmasq | 被 uci-defaults 移到 **5353**，继续负责 DHCP、本机 hosts/租约名 |
| 黑名单 | 默认为空，首次进 Web UI → DNS Filter 添加订阅即可生效 |

端口拓扑：LAN 客户端（DHCP 下发路由器地址）→ ferrous-dns:53 →（本机域名问
`local_dns_server = 127.0.0.1:5353` 的 dnsmasq，其余问上游 DoH 池）。
路由器自身解析走 `/etc/resolv.conf → 127.0.0.1:53`，同样经 ferrous-dns。

## 静态本机解析与 nip.io

`192-168-1-184.nip.io → 192.168.1.184` 有**三层保障**，逐层降低依赖：

1. **系统级 hosts 映射（零 DNS 依赖）**：uci-defaults 向 `/etc/hosts` 写入
   `192.168.1.184 192-168-1-184.nip.io # ferrous-dns`（带归属标记，幂等更新只
   动带标记的行，你在同一行加的其它别名不受影响）。系统解析器 files 优先于
   DNS，所以 ferrous-dns 连接外部 PostgreSQL（主机名走系统解析）、路由器本机
   任何程序、以及 dnsmasq(5353) 的本机解析，都在完全无 DNS 的环境下命中该映射。
2. **ferrous 静态记录**：种子 toml 内置 `[[dns.local_records]]` 两条——通配符
   `*.192-168-1-184.nip.io`（覆盖该 IP 的全部 nip.io 子域）+ apex 精确条目
   （`192-168-1-184.nip.io` 本身，通配符按 RFC 4592 不覆盖域本身）。
   LAN 客户端查询直接由 ferrous 静态应答，不走任何上游 DNS，断网也生效。
   加新条目照抄种子配置里的一段改四个值即可，或在 Web 管理台添加。
3. **上游解析兜底**：rebinding 防护默认关闭后，其余 nip.io / sslip.io 名字
   （如 `nas.nip.io`）由上游 DoH 池正常解析。

配套取舍：`rebinding_protection_enabled` 默认 **关闭**。rebinding 防护会拦截
"公网域名解析到私网 IP"的回答，nip.io / sslip.io 这类域名即 IP 的通配服务
全部误伤；v1.0.x 的例外规则已移入数据库（Web 管理台 DNS Filter 的 allow
规则），toml 无白名单出口。需要该防护时在管理台打开，并对具体域名加 allow。

日志默认 `[logging] level = "warn"`（降噪）；调试时在管理台调回 info/debug。

## 上游分组（直连环境默认）

种子 toml `[[dns.pools]]` 默认三池，按**直连网络实测**设计（境外加密 DoH
不可达、国内公共 DoH 可达但不透传 DNSSEC）：

| 池 | 作用 | 上游 |
| --- | --- | --- |
| `domestic`（条件池，priority 1） | 命中国内域名（内置 100+ 常用域名 + 整个 `.cn`，含全部子域） | 阿里 DoH `dns.alidns.com` + 腾讯 DoH `doh.pub`（443 加密，国内 CDN 结果正确） |
| `general`（默认池，priority 2） | 其余全部域名（含境外） | **AdGuard 无过滤 DoH 优先**（透传型：返回完整 DNSSEC 数据，经 nikki 路由器代理可达）+ 阿里/腾讯 DoH 兜底 |
| `fallback`（priority 3） | 仅当 DoH 全挂时启用 | 明文 `udp://223.5.5.5` / `udp://119.29.29.29`（IP 直连，无解析依赖） |

要点：

- **国内域名**：国内解析器应答，CDN 就近结果正确，全程 443 加密；
- **境外域名**：国内解析的结果可能被污染——被墙站点本就应由 nikki/mihomo
  等代理接管（fake-ip/远程解析），解析层的污染不影响代理访问；直连可用的
  境外站点（如部分 CDN）用国内解析也正常；
- **DNSSEC 开启（`Permissive`）且校验通过**：SEC 需要返回完整 DNSSEC
  记录的透传型上游。实测国内直连可达的公共上游（阿里/腾讯/doh.pub/
  Cloudflare/Google）全部为验证型（剥离 RRSIG），透传型（AdGuard/Quad9/
  Mullvad/NextDNS）直连全被阻断——因此默认池首选 AdGuard 无过滤，经
  **nikki 路由器代理**可达（实测双 KSK 锚验签通过）。nikki 离线时
  Failover 自动落国内 DoH：SEC 在日志里标校验失败，解析不受影响；
- **加国内域名**：往种子 toml `domestic` 池的 `domains` 里加一行即可（该域
  及其全部子域都会命中），或在 Web 管理台 Settings → 上游里改；
- **健康检查**：条件池用其第一个域名（`cn`）的 SOA 探测，不会误杀只能
  解析自有域名的内部上游。

### DNSSEC 校验通过（自建 unbound 验证递归）

实测国内可达的**全部**公共上游（阿里/腾讯/doh.pub/Cloudflare/Google）都
不透传 DNSSEC 记录（根 DNSKEY 查询无 RRSIG），公共路线无法让 SEC 校验
通过。种子 toml 因此默认首选自建 unbound（部署在数据库主机 192.168.1.184）：
它自己从根开始迭代、自带锚验签、返回完整 DNSSEC 数据——ferrous 的 SEC
校验真实通过（查询日志显示 Secure），且天然免疫上游污染（伪造响应无签名
会被 unbound 丢弃）。

在数据库主机上部署（docker）：

```yaml
# /opt/unbound/docker-compose.yml
services:
  unbound:
    image: mvance/unbound:latest
    container_name: unbound
    ports:
      - "53:53/udp"
      - "53:53/tcp"
    restart: unless-stopped
```

`docker compose up -d` 后验证：`dig @127.0.0.1 cloudflare.com DNSKEY +dnssec`
应包含 RRSIG 记录。ferrous 的 `general` 池首选
`udp://192-168-1-184.nip.io:53`（/etc/hosts 静态条目保证零 DNS 依赖解析）；
unbound 不可用时按 Failover 落到国内加密 DoH，此时 SEC 在日志里标校验
失败但解析不受影响。

## flash 写入保护（默认已生效）

查询日志（SQLite）是最大的写放大来源，默认配置已做取舍：

- `log_queries = false` —— 不把每条 DNS 查询落库；要统计在 Web UI 打开；
- `client_tracking_interval = 600` —— 客户端在线状态 10 分钟才写一次库；
- `wal_checkpoint_interval_secs = 300`、`sqlite_cache_size_kb = 8192`、
  `sqlite_mmap_size_mb = 32` —— 按路由器（1GB 内存 / NAND）档位；
- 程序日志走 procd → logd（内存），不落 flash；
- 配置文件 `/etc/ferrous-dns/ferrous-dns.toml` 只在改设置时被写回。

**如果开启查询日志**：建议先把数据目录挪到 USB/extroot（改 toml 的
`[database] path`，黑名单缓存 `lists/` 目录也在它旁边），否则持续写 NAND。

## 外部数据库（PostgreSQL 15+，默认已启用）

固件默认 `backend='postgres'`，连接信息（URL 与密码）由 GitHub Actions 仓库
secrets 在**编译时注入**，仓库本身保持脱敏：

| Secret | 内容（示例占位） |
| --- | --- |
| `FERROUS_PG_URL` | `postgres://用户名@主机:端口/库名` |
| `FERROUS_PG_PASSWORD` | 数据库密码 |
| `FERROUS_DEVICE_MAC` | 可选；路由器 br-lan 的 MAC（如 `AA:BB:CC:DD:EE:FF`） |

注入全程加密：编译时用 AES-256-CBC（PBKDF2，10 万轮迭代）把 URL 与密码
加密成密文种子 `ferrous-dns-pg-secrets.uci-defaults`，固件里只有密文，
仓库与构建日志不出现任何明文连接信息。设备每次启动由 init 现场解密：
URL 写进 toml，密码只进内存并经 `FERROUS_POSTGRES_DATABASE_PASSWORD`
环境变量传给 ferrous-dns（上游设计，管理台、`GET /config`、导出的 toml
里都拿不到它），**不落明文文件**。

解密密钥两级策略：

- **设备绑定（推荐）**：设置 `FERROUS_DEVICE_MAC` 后，解密密钥 =
  sha256("ferrous-pg|" + MAC)，固件里只有密文、没有密钥，**固件单独泄露
  （误发的 Release 产物、被提取的 ipk）无法解密**；换路由器/换网卡要用
  新 MAC 重编译。
- **随机密钥（未设 MAC 时的默认）**：密钥随机生成并随固件存放（构建日志
  有 `::warning` 提醒），可防固件被提取扫描明文，但防不住拿到完整镜像的
  分析者。

开箱即连，无需手动操作。异常时的兜底：

- 密文缺失（未配 secrets 的干净构建）或解密失败（设备 MAC 与编译值不符、
  openssl 缺失）→ init 告警并**回退 SQLite 启动**，DNS 不会中断；
  补齐后 restart 即切换。
- 手工模式保留：uci `ferrous-dns.config` 里配 `pg_url` 选项 + 明文密码
  文件 `/etc/ferrous-dns/pg-password`（0600），init 检测不到密文时走这条路。
- init 把解密出的 URL 写进 toml 的 `backend`/`url` 两行（幂等，支持
  `?sslmode=require` 这类查询参数）；换回 `backend='sqlite'` 并重启，init
  会自动把 toml 恢复成 SQLite。诚实边界：URL（内网地址，不含密码）解密后
  会明文落在设备 toml 里，`sysupgrade -b` 备份会包含它；密码默认不落盘，
  加密模式下备份里只有密文。
- **轮换连接信息**：改仓库 secrets 重新编译。首启种子只在密文缺失时播种，
  已初始化的设备要吃到新凭据：先删 `/etc/ferrous-dns/pg-url.enc` 与
  `pg-password.enc` 再重启（新种子重新播种），或直接重装本包。
- `pg_url` 不能包含 `|`、`"`、`\`、`'` 字符（`FERROUS_PG_URL` secret 由 CI 校验，uci 手工配置时 init 校验）。
- 依赖 `openssl` CLI：固件构建已含 `openssl-util`（Config/ENABLE.conf）；
  单包安装的设备需 `opkg install openssl-util`。
- **公开发布**：固件照常发布 GitHub Release。注入的连接信息全程是 AES 密文，
  固件与 Release 里都无明文；未配 `FERROUS_DEVICE_MAC` 时解密密钥随固件
  存放（提取固件即可解密，属混淆级），配了则固件公开分发也无法解密。
  要发完全不含连接信息的干净版（供他人自行配置），把仓库变量
  `FERROUS_PUBLIC_RELEASE` 设为 `true` 再构建——那一版不注入任何连接
  信息，刷机后按手工模式放一次连接信息即可，未放时自动回退 SQLite
  不影响 DNS。
- **PostgreSQL 不可达时的行为**：服务启动失败由 procd 重试（每小时最多 5 次），
  期间 53 端口无 DNS。`/etc/hosts` 保证路由器本机始终能解析 nip.io 主机名；
  LAN 客户端解析要等 ferrous 恢复。对 DNS 可用性要求高时不要让 PG 单点。
- 注意上游限制：一个库只能被一个 ferrous-dns 实例使用。

## 服务管理

```sh
/etc/init.d/ferrous-dns start|stop|restart
/etc/init.d/ferrous-dns restore_dnsmasq   # 停用后把 dnsmasq 的 DNS 移回 53
```

## 版本升级

- 固件 sysupgrade（保留配置）时，`/etc/ferrous-dns/` 整目录（SQLite 库、
  WAL、黑名单缓存 `lists/`、toml、pg-password）经
  `/lib/upgrade/keep.d/ferrous-dns` 保留，设置不会丢；服务会在启动时回放
  未合并的 WAL。`/etc/hosts` 条目由 uci-defaults 首启重新写入。
- 单包升级（opkg upgrade）：`/etc/config/ferrous-dns` 与
  `/etc/ferrous-dns/ferrous-dns.toml` 是 conffiles，自动保留。
- 改 `Packages/ferrous-dns/Makefile` 的 `PKG_VERSION` 即可升级。
  上游版本发布页：https://github.com/ferrous-networking/ferrous-dns/releases
