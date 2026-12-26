#!/bin/bash
# SPDX-License-Identifier: MIT
# 编译时把 GitHub Actions secrets 注入 ferrous-dns 预装包：
#   FERROUS_PG_URL       → /etc/config/ferrous-dns 的 pg_url（uci 预置值）
#   FERROUS_PG_PASSWORD  → 生成首启 uci-defaults，把密码落到 /etc/ferrous-dns/pg-password（0600）
# 仓库不保存任何真实连接信息；它们只存在于编译产物（ipk/固件）中。
# 未配置 secrets 时静默跳过：init 检测到 pg_url/密码缺失会自动回退 SQLite 启动。
set -euo pipefail

PKG_DIR="${WRT_PKG_DIR:-wrt/package/ferrous-dns}"
[ -f "$PKG_DIR/Makefile" ] || exit 0

if [ -n "${FERROUS_PG_URL:-}" ]; then
	case "$FERROUS_PG_URL" in
		postgres://*) ;;
		*) echo "::error::FERROUS_PG_URL 必须以 postgres:// 开头"; exit 1 ;;
	esac
	case "$FERROUS_PG_URL" in
		*'|'*|*'"'*|*'\'*|*'*'*) echo "::error::FERROUS_PG_URL 含 sed 元字符（| \" \\ *）"; exit 1 ;;
	esac
	sed -i "s|^[[:space:]]*option pg_url .*|\	option pg_url '$FERROUS_PG_URL'|" "$PKG_DIR/files/ferrous-dns.config"
	echo "ferrous-dns: 已注入 FERROUS_PG_URL（仅固件）"
fi

if [ -n "${FERROUS_PG_PASSWORD:-}" ]; then
	# base64 转一手，避免密码里的特殊字符破坏生成的 shell 脚本
	PW_B64="$(printf '%s' "$FERROUS_PG_PASSWORD" | base64)"
	SEED="$PKG_DIR/files/ferrous-dns-pg-secrets.uci-defaults"
	{
		echo '#!/bin/sh'
		echo '# ferrous-dns PostgreSQL 密码种子（编译时注入，仅存在于固件）'
		echo 'mkdir -p /etc/ferrous-dns'
		echo 'umask 077'
		echo "printf '%s' '$PW_B64' | base64 -d > /etc/ferrous-dns/pg-password"
		echo 'chmod 600 /etc/ferrous-dns/pg-password'
		echo 'exit 0'
	} > "$SEED"
	echo "ferrous-dns: 已生成首启密码种子（仅固件）"
fi

exit 0
