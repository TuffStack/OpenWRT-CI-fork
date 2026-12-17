# 高质量<免费>交流群

[IPQ技术讨论群](https://qm.qq.com/q/v7nMhzB4oU)

# 高质量<付费>中转站

[LiBwrt-Ai](https://api.zipimg.cn/register?aff=FFPS3UMJ8HJD)

# 本地编译器

https://github.com/VIKINGYFY/OWRT-Tools.git

# 自用修改版插件

https://github.com/VIKINGYFY/packages.git

# OpenWRT-CI

官方版：

https://github.com/immortalwrt/immortalwrt.git

自用版：

https://github.com/VIKINGYFY/immortalwrt.git

大雕版（每次编译同样出一份）：

https://github.com/coolsnowwolf/lede.git

# U-BOOT

高通版-沉心：

https://github.com/chenxin527/uboot-qsdk12.5-build.git

高通版-小猪：

https://github.com/1980490718/u-boot-2016.git

联发科-全新版：

https://github.com/VIKINGYFY/UBOOT-CI/releases

联发科-官方版：

https://drive.wrt.moe/uboot/mediatek

# 固件简要说明

固件每天早上5点自动编译。

固件信息里的时间为编译开始的时间，方便核对上游源码提交时间。

当前仅编译 IPQ53XX(qualcommbe / JDCloud RE-CS-08，即京东云太乙Plus ER2) 系列，共输出四个固件：

| 固件 | 上游 | 插件组合 |
| --- | --- | --- |
| `VIKINGYFY-IPQ53XX-HP` | VIKINGYFY/immortalwrt (owrt) | homeproxy |
| `VIKINGYFY-IPQ53XX-NIKKI` | VIKINGYFY/immortalwrt (owrt) | nikki(mihomo) |
| `LEDE-IPQ53XX-HP` | coolsnowwolf/lede (master) | homeproxy |
| `LEDE-IPQ53XX-NIKKI` | coolsnowwolf/lede (master) | nikki(mihomo) |

所有固件走同一条 `IPQ53XX-Build` 流水线，共用同一台自托管 runner，`max-parallel: 1` 串行构建。

ER2 的硬件修补（MAC 分区名 factory→0:ART、内核 FIT 改 lzma）对两套源码同样生效；
大雕源码的 re-cs-08 是 KERNEL_SIZE 7168k，比自用版更宽松。

### SFP / 猫棒自适应

光口默认保留上游 DTS 的 `phylink + sfp` 逻辑，插入猫棒后自动选择 1000BASE-X /
2500BASE-X / 10GBASE-R，不再强制 2500base-x。上游 `02_network` 已把 `sfp` 和
`lan1~lan3` 一起放进 `br-lan`，管理地址 `192.168.1.1` 与猫棒后台 `192.168.1.10`
同网段，可直接访问。

个别猫棒速率上报异常导致不起链或频繁掉线时，在 `Config/BASE.txt` 取消
`CONFIG_WRT_SFP_FIXED_2G5=y` 的注释，即可回退到固定 2500base-x；这是兼容兜底，
不是默认行为。

全系默认带 Docker；MosDNS 默认不安装。安装 Docker 前注意 rootfs 空间，空间不足时
需要在设备上扩展分区（涉及 GPT 修改，请先备份），CI 不会自动改分区表。

四个固件都由 `Config/builds.json` 的 `builds` 数组驱动；要增加或调整组合，只改清单即可。

## 手动编译

Actions → Run workflow → `IPQ53XX-Build`：

- `SOURCE`：选择上游（ALL / VIKINGYFY / LEDE）
- `PROFILE`：选择插件组合（ALL / homeproxy / nikki）
- 两项都选 ALL 即定时自动编译的全量组合；只想要单个固件就分别选具体值。
- `TEST`（仅输出配置文件）与 `WRT_CLEAN`（彻底重编）同样生效。

# 目录简要说明

workflows——自定义CI配置

Scripts——自定义脚本

Config——自定义配置

## 构建清单

`Config/builds.json` 是唯一真源：

- `sources`：上游仓库、分支与该源码专属包 `packages`（如 VIKINGYFY 的 `fullconenat-sonic`、LEDE 的 `kmod-nft-fullcone`）
- `feeds`：所有可用包源（名称、仓库、分支、`mode`、`prune`）
- `commonFeeds`：每个固件都要准备的基础包源
- `profiles`：插件组合 —— 该组合额外安装的包 `packages` 与仅该组合需要的包源 `feeds`
- `builds`：固件列表 —— 产物名 + 上游 + 插件组合

`Build.yml` 的 `plan` 作业用 `python3` 读取清单，按手动输入过滤并生成构建矩阵，
再把展开后的包清单与包源交给 `WRT-CORE.yml`；两个脚本只消费数据，不含任何硬编码。

包源有两种 `mode`：

- `package`（默认）：从仓库克隆到持久缓存，再把包复制进 `package/`（`special` 可选 `pkg` / `name`）
- `official-packages`：从官方仓库克隆到持久缓存，按 `copy` 精确复制列出的包目录到 `package/`，
  `prune` 清理源码自带或上轮残留的同名包。`nikki` 走这条路径，源为官方
  `nikkinikki-org/OpenWrt-nikki`，只复制 `nikki` / `luci-app-nikki` / `mihomo-alpha`，
  不注册 feed、不执行 `feeds install -a`，避免把 `mihomo-meta` 等冲突包带进 Kconfig。
  代理类源只挂在需要它的 profile 下。

### feed 禁用

`Config/BASE.txt` 里的 `CONFIG_FEED_xxx=n` 同时是"禁用哪些 feed"的唯一真源：
`.github/scripts/prepare-feeds.sh` 会读这三行，在 `feeds.conf` / `feeds.conf.default` 中
取消注册，并清掉 `feeds/<name>` 与 `package/feeds/<name>` 的残留（`Sync Code` 的
`git clean -e feeds` 会保留旧 clone）。仅设 `CONFIG_FEED_*=n` 挡不住
`./scripts/feeds update -a` 克隆并扫描整个 feed，Qt5/Qt6 的 Kconfig 噪声就来自这里。

**新增一个插件固件**（无需改脚本）：

1. 在 `feeds` 里声明插件源（若需要）
2. 在 `profiles` 里加一个组合，写 `packages` 与 `feeds`
3. 在 `builds` 里加一行指定产物名、上游、组合（`name` 也是 Release tag 前缀，必须唯一，`plan-builds.py` 会自检）
4. 在 `Build.yml` 的 `PROFILE` 下拉框加一个选项（仅影响手动单选，ALL 会自动包含新组合）

## 插件控制

- `Config/BASE.txt`：目标平台、设备、构建参数与内核瘦身项（不含包选择项）
- `Config/ENABLE.conf`：全局必装包，一行一个裸包名
- `Config/PRIVATE.txt`：可选本地覆盖（不入库）
- `Scripts/Configure.sh`：唯一的 `.config` 生成器。生成后跑两遍 `make defconfig`，
  把白名单外的**应用层插件**压成 `=n`；`kmod-*` / `lib*` 等依赖类包保持不动，
  由 OpenWrt 的依赖解析决定，避免误伤 `DEPENDS`。再校验白名单并导出包清单报告。

两套源码（含大雕 LEDE 自带的插件）因此受同一份白名单控制，不再需要手写 `=n` 清单。

白名单在首遍 `make defconfig` 后会自动适配源码差异：某包在当前源码只有架构变体时
（如 LEDE 的 `autocore-arm` / `autocore-x86`，immortalwrt 则是单个 `autocore`），
按 `CONFIG_TARGET_ARCH_PACKAGES` 选中对应变体并补成 `=y`；源码完全不提供的条目只写进
`packages-unavailable-*` 报告，不刷 warning。真正需要关注的只剩"符号存在但被依赖关闭"的项。

VIKINGYFY 源码的 `fullconenat-sonic` 与 `kmod-nft-fullcone` 互斥，且两套源码提供的
fullcone 实现不同：VIKINGYFY 用 `fullconenat-sonic`（含 LuCI 设置页），LEDE 用
`kmod-nft-fullcone`（来自其 `fullconenat-nft`）。因此这两个包写在 `sources.<上游>.packages`，
由 `plan-builds.py` 按构建并入白名单，不放进全局 `ENABLE.conf`，避免每次构建都因包不存在或
依赖冲突而告警。

> 若打包阶段报 `依赖的软件包 xxx 在所有仓库都未提供`，通常是某个依赖包被压成了 `=n`。
> 对照构建报告 `packages-*.txt` 与 `Config/builds.json` 的 profile 包清单即可定位；
> 需要常驻的底层依赖请加进 `Config/ENABLE.conf`，而不是写进某个 profile。

## Star History

<a href="https://www.star-history.com/?repos=vikingyfy%2Fopenwrt-ci&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=vikingyfy/openwrt-ci&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=vikingyfy/openwrt-ci&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=vikingyfy/openwrt-ci&type=date&legend=top-left" />
 </picture>
</a>
