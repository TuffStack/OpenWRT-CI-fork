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
2. **ferrous 静态记录**：种子 toml 内置 `[[dns.local_records]]` 同名条目。
   LAN 客户端查询直接由 ferrous 静态应答，不走任何上游 DNS，断网也生效。
   加新条目照抄种子配置里的一段改四个值即可，或在 Web 管理台添加。
3. **上游解析兜底**：rebinding 防护默认关闭后，其余 nip.io / sslip.io 名字
   （如 `nas.nip.io`）由上游 DoH 池正常解析。

配套取舍：`rebinding_protection_enabled` 默认 **关闭**。rebinding 防护会拦截
"公网域名解析到私网 IP"的回答，nip.io / sslip.io 这类域名即 IP 的通配服务
全部误伤；v1.0.x 的例外规则已移入数据库（Web 管理台 DNS Filter 的 allow
规则），toml 无白名单出口。需要该防护时在管理台打开，并对具体域名加 allow。

日志默认 `[logging] level = "warn"`（降噪）；调试时在管理台调回 info/debug。

## 国内外分流上游（默认已启用）

默认上游不再是境外 DNS 一把抓，而是三池分流（种子 toml `[[dns.pools]]`）：

| 池 | 作用 | 上游 |
| --- | --- | --- |
| `domestic`（条件池，priority 1） | 命中国内域名（内置 100+ 常用域名 + 整个 `.cn`，含全部子域） | 阿里 DoH `dns.alidns.com` + 腾讯 DoH `doh.pub`（443 加密，国内应答 = 正确的国内 CDN 结果） |
| `foreign`（默认池，priority 2） | 其余全部域名 | AdGuard 无过滤 + Quad9 无过滤 + dns.sb 的 DoH（443 TLS 加密，DNSSEC 验证，无过滤——拦截决策交给 ferrous 自己） |
| `fallback`（priority 3） | 仅当 `foreign` 健康检查全挂（国际链路抖动）时启用 | 明文 `udp://223.5.5.5` / `udp://119.29.29.29`，保证有解析可用 |

效果与取舍：

- **防污染**：国外域名全程 443 TLS 加密到境外验证型解析器，没有明文 UDP 查询可被注入/劫持；
- **不泄露**：没有明文查询出境，链路侧只能看到加密连接，看不到查询内容；
- **分流正确性**：国内域名由国内解析器应答（CDN 就近），国外域名由国外解析器应答；
- **DNSSEC**：`dnssec_mode = "Permissive"`（验证并打标记，验证失败不拒绝——严格模式改 `Strict`）；
- 加国内域名：往种子 toml `domestic` 池的 `domains` 里加一行即可（该域及其全部子域都会命中），或在 Web 管理台 Settings → 上游里改；
- 健康检查：条件池用其第一个域名（`cn`）的 SOA 探测，不会误杀只能解析自有域名的内部上游。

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

注入位置：URL 写进 uci 预置值；密码生成首启 uci-defaults 脚本，开机时落到
`/etc/ferrous-dns/pg-password`（0600）。两者都只存在于编译产物（ipk/固件）里。

配置好 secrets 后开箱即连，无需手动操作。缺失时的兜底：

- `FERROUS_PG_URL` 未注入或密码文件缺失/为空 → init 告警并**回退 SQLite 启动**，
  DNS 不会中断；补齐后 restart 即切换。
- 换连接信息：改仓库 secrets 重新编译，或手动改 uci/密码文件后 restart。
- init 启动前把 `pg_url` 写进 toml 的 `backend`/`url` 两行（幂等，支持
  `?sslmode=require` 这类查询参数）；换回 `backend='sqlite'` 并重启，init
  会自动把 toml 恢复成 SQLite。
- 密码经 `FERROUS_POSTGRES_DATABASE_PASSWORD` 环境变量传入（上游设计，
  管理台、`GET /config`、导出的 toml 里都拿不到它）。诚实提示：密码文件在
  `/etc/ferrous-dns/` 保留目录内，`sysupgrade -b` 备份会包含——密码要在
  重启/升级后仍然可用，就必须明文落在路由器 flash 上，这是所有方式的共同限制。
- **轮换密码**：首启种子只在密码文件缺失时播种（sysupgrade 保留的设备密码
  不被编译值覆盖）；改密码直接编辑 `/etc/ferrous-dns/pg-password` 后 restart，
  要重置回编译时密码就删掉该文件后重装本包/重启。
- `pg_url` 不能包含 `|`、`"`、`\`、`'` 字符（`FERROUS_PG_URL` secret 由 CI 校验，uci 手工配置时 init 校验）。
- **发布分轨（凭据不外漏）**：默认构建注入连接信息，但 Release 步骤检测到注入
  标记（`wrt/.ferrous-has-secrets`）会**自动跳过公开发布**，固件只保留在构建主机
  `./wrt/upload/`；需要发公开版时把仓库变量 `FERROUS_PUBLIC_RELEASE` 设为
  `true` 再构建——那一版不注入任何连接信息（干净固件），刷机后按上面步骤放
  一次密码文件即可，未放密码时自动回退 SQLite 不影响 DNS。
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
