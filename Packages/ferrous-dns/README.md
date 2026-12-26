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

内置 `[[dns.local_records]]` 静态记录：`192-168-1-184.nip.io → 192.168.1.184`。
静态记录不走任何上游 DNS，断网也生效（等同本机 hosts）。加新条目照抄种子
配置里的一段改四个值即可，或在 Web 管理台添加。

配套取舍：`rebinding_protection_enabled` 默认 **关闭**。rebinding 防护会拦截
"公网域名解析到私网 IP"的回答，nip.io / sslip.io 这类域名即 IP 的通配服务
全部误伤；v1.0.x 的例外规则已移入数据库（Web 管理台 DNS Filter 的 allow
规则），toml 无白名单出口。需要该防护时在管理台打开，并对具体域名加 allow。

日志默认 `[logging] level = "warn"`（降噪）；调试时在管理台调回 info/debug。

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

## 外部数据库（PostgreSQL 15+）

默认 SQLite。切外部 PostgreSQL：

```sh
uci set ferrous-dns.main.backend='postgres'
uci set ferrous-dns.main.pg_url='postgres://ferrous@192.168.1.100:5432/ferrous'
uci commit ferrous-dns

# 密码放 root-only 文件（一行、0600；不进 uci/toml，管理台与 GET /config 看不到）
umask 077
echo '你的密码' > /etc/ferrous-dns/pg-password
/etc/init.d/ferrous-dns restart
```

- init 启动前把 `pg_url` 写进 toml 的 `backend`/`url` 两行（幂等，支持
  `?sslmode=require` 这类查询参数）；换回 `backend='sqlite'` 并重启，init
  会自动把 toml 恢复成 SQLite。
- 密码经 `FERROUS_POSTGRES_DATABASE_PASSWORD` 环境变量传入（上游设计，
  管理台、`GET /config`、导出的 toml 里都拿不到它）。诚实提示：密码文件在
  `/etc/ferrous-dns/` 保留目录内，`sysupgrade -b` 备份会包含——密码要在
  重启/升级后仍然可用，就必须明文落在路由器 flash 上，这是所有方式的共同限制。
- `pg_url` 不能包含 `|`、`"`、`\` 字符。
- 数据库用户只需对该库有 owner 权限；建表/迁移由服务在每次启动时完成。
- 注意上游限制：一个库只能被一个 ferrous-dns 实例使用。

## 服务管理

```sh
/etc/init.d/ferrous-dns start|stop|restart
/etc/init.d/ferrous-dns restore_dnsmasq   # 停用后把 dnsmasq 的 DNS 移回 53
```

## 版本升级

- 固件 sysupgrade（保留配置）时，`/etc/ferrous-dns/` 整目录（SQLite 库、
  WAL、黑名单缓存 `lists/`、toml）都在 `/etc/sysupgrade.keep` 保留清单里，
  设置不会丢；服务会在启动时回放未合并的 WAL。
- 单包升级（opkg upgrade）：`/etc/config/ferrous-dns` 与
  `/etc/ferrous-dns/ferrous-dns.toml` 是 conffiles，自动保留。
- 改 `Packages/ferrous-dns/Makefile` 的 `PKG_VERSION` 即可升级。
  上游版本发布页：https://github.com/ferrous-networking/ferrous-dns/releases
