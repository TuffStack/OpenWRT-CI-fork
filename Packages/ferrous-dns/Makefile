# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=ferrous-dns
PKG_VERSION:=1.0.2
PKG_RELEASE:=1

PKG_LICENSE:=MIT OR Apache-2.0
PKG_MAINTAINER:=TuffStack

FERROUS_ARCH:=

ifeq ($(ARCH),aarch64)
  FERROUS_ARCH:=arm64
endif
ifeq ($(ARCH),x86_64)
  FERROUS_ARCH:=amd64
endif

# 上游只发预编译静态二进制（musl），与 lucky 同样的 skip 约定；
# 多架构共用一个 Makefile 时无法固定单一哈希。
PKG_SOURCE:=ferrous-dns-linux-$(FERROUS_ARCH).tar.gz
PKG_SOURCE_URL:=https://github.com/ferrous-networking/ferrous-dns/releases/download/v$(PKG_VERSION)
PKG_HASH:=skip
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)-$(PKG_VERSION)

include $(INCLUDE_DIR)/package.mk

define Package/ferrous-dns
  SECTION:=net
  CATEGORY:=Network
  TITLE:=High-performance DNS server with network-wide ad-blocking
  DEPENDS:=@(aarch64||x86_64) +openssl-util
  URL:=https://github.com/ferrous-networking/ferrous-dns
endef

define Package/ferrous-dns/description
 Ferrous DNS: Rust 实现的 DNS 服务 + 全网去广告（AdGuard Home / Pi-hole 同类）。
 预装即用：占用 53 端口提供 DNS，8080 端口提供 Web 管理台；
 dnsmasq 被 uci-defaults 移到 5353 继续 DHCP 与本机解析。
 默认 SQLite 落库并已做 flash 写入优化（查询日志默认关闭），
 支持 [database] backend = "postgres" 切换外部 PostgreSQL。
endef

define Package/ferrous-dns/conffiles
/etc/config/ferrous-dns
/etc/ferrous-dns/ferrous-dns.toml
endef

define Build/Prepare
	gzip -dc $(DL_DIR)/$(PKG_SOURCE) | $(HOST_TAR) -C $(PKG_BUILD_DIR) -xf -
	$(Build/Patch)
endef

define Build/Compile
endef

define Package/ferrous-dns/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/ferrous-dns $(1)/usr/bin/ferrous-dns
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/ferrous-dns.init $(1)/etc/init.d/ferrous-dns
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/ferrous-dns.config $(1)/etc/config/ferrous-dns
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/ferrous-dns.uci-defaults $(1)/etc/uci-defaults/99-ferrous-dns
# CI 注入的首启密码种子（编译时生成，仓库里可能不存在）
ifneq ($(wildcard ./files/ferrous-dns-pg-secrets.uci-defaults),)
	$(INSTALL_BIN) ./files/ferrous-dns-pg-secrets.uci-defaults $(1)/etc/uci-defaults/30-ferrous-dns-pg-secrets
endif
	$(INSTALL_DIR) $(1)/usr/share/ferrous-dns
	$(INSTALL_DATA) ./files/ferrous-dns.toml $(1)/usr/share/ferrous-dns/ferrous-dns.default.toml
	# sysupgrade 只读 /lib/upgrade/keep.d/：把数据库目录列进保留清单，
	# 保留配置升级时 SQLite 库（订阅/分组/账号）、WAL、lists 缓存与 toml 一并保留
	$(INSTALL_DIR) $(1)/lib/upgrade/keep.d
	echo '/etc/ferrous-dns/' > $(1)/lib/upgrade/keep.d/ferrous-dns
endef

$(eval $(call BuildPackage,ferrous-dns))
