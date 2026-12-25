#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

PACKAGE_PATH="./package"

#修补命令统一入口：FIX <名称> <守卫目录> <命令...>
#守卫目录不存在时直接跳过，保证在 bash -e 下不中断
FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2

	[ -d "$GUARD" ] || return 0

	echo " "
	if "$@"; then
		echo "$NAME has been fixed!"
	else
		echo "$NAME fix failed; continuing!"
	fi
}

#修改vantage进度条标签字体（anothaDev/luci-theme-vantage#52）
FIX "theme-vantage" "$PACKAGE_PATH/luci-theme-vantage" sed -i \
	-e '/^\/\* progress bars: thin track/,$ { /^\.cbi-progressbar::before {/,/^}/ { s/^[[:space:]]*font: 500 var(--fs-micro)\/1\.2 var(--mono);/\tfont: inherit; line-height: normal;/; } }' \
	"$PACKAGE_PATH/luci-theme-vantage/luci-theme-vantage/htdocs/luci-static/vantage/vantage.css"

LUCKY_VER="${LUCKY_VER:-}"
LUCKY_TAG="${LUCKY_TAG:-lucky_docker}"
LUCKY_FALLBACK_VER="3.8.1"

# 解析 release.66666.host（文件服务根目录）上的最新 lucky 版本：
# 目录名形如 ./v3.8.1/（稳定版）或 ./v3.10.0beta/（beta 版）。
# 默认在全部目录里取版本号最新的一条（含 beta）；同一版本号同时存在
# 稳定版与 beta 时，稳定版优先。
# 输出 "版本 beta后缀" 两个空格分隔字段；beta 目录的子目录/包文件名不含 beta，
# 由 LUCKY_BASE 用 ${LUCKY_VER}${LUCKY_BETA}/${LUCKY_VER}_${LUCKY_TAG} 还原。
LUCKY_RESOLVE_VER() {
	local HTML X VER BETA FLAG MAXVER PAIRS
	HTML="$(curl -fsSL --connect-timeout 10 --max-time 30 'https://release.66666.host/' 2>/dev/null || true)"
	PAIRS="$(printf '%s' "$HTML" \
		| grep -oE 'href="\./v[0-9][^"/]*/' \
		| sed 's|^href="\./v||; s|/$||' \
		| sort -u \
		| while IFS= read -r X; do
			BETA="${X##*[0-9]}"
			VER="${X%"$BETA"}"
			FLAG=1
			[ -n "$BETA" ] || FLAG=0
			printf '%s %s\n' "$VER" "$FLAG"
		done)"
	[ -n "$PAIRS" ] || return 0
	MAXVER="$(printf '%s\n' "$PAIRS" | awk '{print $1}' | sort -uV | tail -n1)"
	BETA="$(printf '%s\n' "$PAIRS" | awk -v v="$MAXVER" '
		$1 == v {
			if ($2 == 0) { found = 1; exit }
			b = "beta"
		}
		END { if (!found && b == "beta") print "beta" }')"
	printf '%s %s\n' "$MAXVER" "$BETA"
}

if [ -z "$LUCKY_VER" ]; then
	LUCKY_RESOLVED="$(LUCKY_RESOLVE_VER || true)"
	LUCKY_VER="${LUCKY_RESOLVED%% *}"
	LUCKY_BETA="${LUCKY_RESOLVED#* }"
fi
LUCKY_BETA="${LUCKY_BETA:-}"
case "$LUCKY_VER" in
	[0-9]*.[0-9]*) echo "lucky version: $LUCKY_VER${LUCKY_BETA:+ (beta: $LUCKY_BETA)}" ;;
	*)	echo "::warning::lucky 最新版本获取失败，回退固定版本 $LUCKY_FALLBACK_VER"
		LUCKY_VER="$LUCKY_FALLBACK_VER"
		LUCKY_BETA="${LUCKY_BETA:-}"
		;;
esac
LUCKY_BASE="https://release.66666.host/v${LUCKY_VER}${LUCKY_BETA}/${LUCKY_VER}_${LUCKY_TAG}"
LUCKY_MK="$(find "$PACKAGE_PATH" -maxdepth 4 -type f -wholename '*/lucky/Makefile' -print -quit 2>/dev/null)"
if [ -f "$LUCKY_MK" ]; then
	echo " "

	sed -i \
		-e "s/^PKG_VERSION:=.*/PKG_VERSION:=$LUCKY_VER/" \
		-e 's#https://github\.com/gdy666/lucky/releases/download/v[$](PKG_VERSION)/\{0,1\}#'"$LUCKY_BASE"'#g' \
		-e 's#_Linux_[$](LUCKY_ARCH)\.tar\.gz#_Linux_$(LUCKY_ARCH)_'"$LUCKY_TAG"'.tar.gz#g' \
		"$LUCKY_MK"

	#兼容tar包内带一层目录的情况，把lucky二进制平铺到编译目录
	awk '
		/(tar|HOST_TAR)/ && /PKG_BUILD_DIR/ && !n {
			print
			print "\t[ -f $(PKG_BUILD_DIR)/lucky ] || find $(PKG_BUILD_DIR) -type f -name lucky -exec mv -f {} $(PKG_BUILD_DIR)/lucky \\;"
			n = 1
			next
		}
		{ print }
	' "$LUCKY_MK" > "$LUCKY_MK.tmp" && mv -f "$LUCKY_MK.tmp" "$LUCKY_MK"

	grep -nE 'PKG_VERSION:=|release\.66666\.host' "$LUCKY_MK"
	echo "lucky has been fixed!"
else
	echo "lucky not found; skipping!"
fi

#修改natmapt菜单位置
FIX "natmapt" "$PACKAGE_PATH/luci-app-natmapt" sed -i "s/network/services/g" \
	"$PACKAGE_PATH/luci-app-natmapt/root/usr/share/luci/menu.d/luci-app-natmap.json"
