#!/bin/bash
# SPDX-License-Identifier: MIT
# 编译时把 GitHub Actions secrets 注入 ferrous-dns 预装包：
#   FERROUS_PG_URL        → AES-256-CBC 加密成 /etc/ferrous-dns/pg-url.enc 种子
#   FERROUS_PG_PASSWORD   → AES-256-CBC 加密成 /etc/ferrous-dns/pg-password.enc 种子
#   FERROUS_DEVICE_MAC    → 可选；设置后密钥与设备 MAC 绑定（固件单独泄露无法解密），
#                           不设置则使用随构建生成的随机密钥（混淆级，密钥随固件落盘）
# 仓库与固件内均无明文连接信息；设备启动时 init 现场解密进内存后连接。
# 公开发布模式（FERROUS_PUBLIC_RELEASE=true）不注入任何连接信息（干净固件）。
# secrets 未配置时静默跳过：init 检测不到密文会自动回退 SQLite 启动。
set -euo pipefail

# Custom Packages 步骤 cwd 是 wrt/，用绝对路径免疫工作目录变化
PKG_DIR="${WRT_PKG_DIR:-${GITHUB_WORKSPACE:-.}/wrt/package/ferrous-dns}"
[ -f "$PKG_DIR/Makefile" ] || exit 0

SEED="$PKG_DIR/files/ferrous-dns-pg-secrets.uci-defaults"

case "${FERROUS_PUBLIC_RELEASE:-}" in
	true | True | TRUE | 1 | yes | Yes | YES)
		echo "::notice::FERROUS_PUBLIC_RELEASE 已启用：本次构建不注入连接信息（干净固件，可公开发布）"
		exit 0
		;;
esac

# 每次构建重写种子，防止持久工作区里上一轮的旧密文混入本次构建
rm -f "$SEED"

clean_value() {
	printf '%s' "$1" | tr -d '\r\n'
}

encrypt_b64() { # $1=明文 $2=密钥(hex)  → 单行 base64(AES-256-CBC)
	printf '%s' "$1" | openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -salt \
		-pass "pass:$2" | base64 -w0
}

HAVE_URL=0
HAVE_PW=0
KEY_HEX=""
MAC_MODE=0

if [ -n "${FERROUS_PG_URL:-}" ] || [ -n "${FERROUS_PG_PASSWORD:-}" ]; then
	FERROUS_PG_URL="$(clean_value "${FERROUS_PG_URL:-}")"
	FERROUS_PG_PASSWORD="$(clean_value "${FERROUS_PG_PASSWORD:-}")"

	if [ -n "${FERROUS_DEVICE_MAC:-}" ]; then
		# 设备绑定模式：密钥 = sha256("ferrous-pg|" + 设备 MAC)；固件里只有密文
		MAC="$(clean_value "$FERROUS_DEVICE_MAC" | tr 'a-f' 'A-F')"
		case "$MAC" in
			??:??:??:??:??:??) ;;
			*) echo "::error::FERROUS_DEVICE_MAC 必须是形如 AA:BB:CC:DD:EE:FF 的 MAC 地址"; exit 1 ;;
		esac
		KEY_HEX="$(printf 'ferrous-pg|%s' "$MAC" | sha256sum | awk '{print $1}')"
		MAC_MODE=1
	else
		# 无设备绑定：随机密钥随种子脚本落盘（混淆级：防提取扫描，不防持有镜像的分析者）
		KEY_HEX="$(openssl rand -hex 32)"
		echo "::warning::未设置 FERROUS_DEVICE_MAC secret：密钥随机生成并随固件存放（混淆级加密）。"
		echo "::warning::要固件单独泄露也无法解密，请添加 secret FERROUS_DEVICE_MAC（路由器 br-lan 的 MAC）后重新构建。"
	fi

	URL_ENC=""
	PW_ENC=""
	if [ -n "$FERROUS_PG_URL" ]; then
		case "$FERROUS_PG_URL" in
			postgres://*) ;;
			*) echo "::error::FERROUS_PG_URL 必须以 postgres:// 开头"; exit 1 ;;
		esac
		case "$FERROUS_PG_URL" in
			*'|'*|*'"'*|*'\'*|*"'"*) echo "::error::FERROUS_PG_URL 含非法字符（| \" \\ '）"; exit 1 ;;
		esac
		URL_ENC="$(encrypt_b64 "$FERROUS_PG_URL" "$KEY_HEX")"
		HAVE_URL=1
	fi
	if [ -n "$FERROUS_PG_PASSWORD" ]; then
		PW_ENC="$(encrypt_b64 "$FERROUS_PG_PASSWORD" "$KEY_HEX")"
		HAVE_PW=1
	fi

	# 种子脚本：只落密文（随机密钥模式额外落 pg.key），不含任何明文连接信息
	{
		echo '#!/bin/sh'
		echo '# ferrous-dns PostgreSQL 连接信息密文种子（编译时注入，仅存在于固件）'
		if [ "$MAC_MODE" -eq 1 ]; then
			echo '# 密钥与设备 MAC 绑定：init 启动时由 br-lan MAC 现算，固件单独泄露不可解密'
		else
			echo '# 混淆级加密：解密密钥随本种子落盘（防提取扫描，不防持有完整镜像的分析者）'
		fi
		echo '# 只在密文缺失时播种；轮换 = 编辑固件 secrets 后重新编译'
		echo '[ -s /etc/ferrous-dns/pg-url.enc ] && exit 0'
		echo 'mkdir -p /etc/ferrous-dns'
		echo 'umask 077'
		if [ "$HAVE_URL" -eq 1 ]; then
			# 设备上可能没有独立 base64 命令（定制固件裁剪了 busybox applet），
			# 解码用 openssl 自带的 base64 模式（设备必有 openssl，见 README 依赖）
			echo "printf '%s' '$URL_ENC' | openssl base64 -d -A > /etc/ferrous-dns/pg-url.enc"
		fi
		if [ "$HAVE_PW" -eq 1 ]; then
			echo "printf '%s' '$PW_ENC' | openssl base64 -d -A > /etc/ferrous-dns/pg-password.enc"
		fi
		if [ "$MAC_MODE" -eq 0 ]; then
			echo "printf '%s' '$KEY_HEX' > /etc/ferrous-dns/pg.key"
		fi
		echo 'chmod 600 /etc/ferrous-dns/pg-url.enc /etc/ferrous-dns/pg-password.enc /etc/ferrous-dns/pg.key 2>/dev/null'
		echo 'exit 0'
	} > "$SEED"
	echo "ferrous-dns: 已生成加密连接信息种子（MAC 绑定=$MAC_MODE，仅固件，无明文）"
fi

# 注入发生时给出可见提示：固件照常发布 Release，连接信息在固件里全程是密文
if [ "$HAVE_URL" -eq 1 ] || [ "$HAVE_PW" -eq 1 ]; then
	if [ "$MAC_MODE" -eq 1 ]; then
		echo "::notice::ferrous-dns 固件已内嵌加密的 PostgreSQL 连接信息（AES 密文，无明文）——密钥与设备 MAC 绑定，固件公开分发也无法解密"
	else
		echo "::notice::ferrous-dns 固件已内嵌加密的 PostgreSQL 连接信息（AES 密文，无明文），将照常发布 Release——建议设置 FERROUS_DEVICE_MAC secret（路由器 br-lan 的 MAC），使固件公开分发也无法解密"
	fi
fi

exit 0
