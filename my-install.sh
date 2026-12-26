#!/usr/bin/env bash
# ==============================================================================
#  3X-UI 完整一键安装脚本（my-install.sh · 中文完整版）
#
#  作用：在全新 Linux 服务器上无人值守完成：
#        1) 下载并执行官方安装器（优先取你自己的 GitHub fork，失败回退上游）
#        2) 面板端口默认 54321，账号密码随机生成，安装完自动打印
#        3) 系统语言设置为中文（zh_CN.UTF-8）
#        4) 管理菜单（x-ui 命令）替换为中文版，并校验文件哈希
#
#  用法（需 root）：
#    bash <(curl -Ls https://raw.githubusercontent.com/HeiMao-AK/3x-ui/main/my-install.sh)
#    # 备用线路：
#    bash <(curl -Ls https://cdn.jsdelivr.net/gh/HeiMao-AK/3x-ui@main/my-install.sh)
#
#  可选环境变量：
#    XUI_VERSION=v3.13.0    指定版本；默认 v3.13.0；latest 为最新稳定版；dev-latest 为开发版
#    XUI_PANEL_PORT=54321   面板端口，默认 54321
#    XUI_USERNAME=admin     面板用户名，默认随机 10 位
#    XUI_PASSWORD=xxxx      面板密码，默认随机 10 位
#    XUI_WEB_BASE_PATH=xxx  Web 根路径（不带斜杠），默认随机 18 位
#    XUI_DB_TYPE=postgres   数据库类型，默认 sqlite
#    XUI_SERVER_IP=1.2.3.4  手动指定公网 IP（用于拼接访问地址，默认自动探测）
#    XUI_SETUP_LOCALE=0     跳过“系统语言改为中文”
#    XUI_ZH_MENU=0          跳过“管理菜单替换为中文版”
# ==============================================================================

set -u

# ============================== 可自定义配置 ==================================
# 你的 GitHub 用户名与 fork 的仓库名
OWNER="HeiMao-AK"
REPO="3x-ui"

# 安装包与官方安装器的上游仓库（一般不用改）
UPSTREAM_OWNER="MHSanaei"
UPSTREAM_REPO="3x-ui"

# 默认安装的版本与面板端口（可用环境变量覆盖）
DEFAULT_VERSION="v3.13.0"
DEFAULT_PANEL_PORT="54321"

# 中文菜单脚本（放在你的 fork 根目录）与其 SHA-256，防止下载到损坏/被篡改的文件
ZH_MENU_NAME="x-ui.zh.sh"
ZH_MENU_SHA256="57a07a523611b8d6aaaeea08da73cf223f6b18a0694f10b0b81d6d3e04a9b66d"

# 面板安装路径（一般不用改）
XUI_HOME="/usr/local/x-ui"
XUI_SH="${XUI_HOME}/x-ui.sh"
XUI_BIN="/usr/bin/x-ui"
RESULT_FILE="/etc/x-ui/install-result.env"
# ==============================================================================

red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
cyan='\033[0;36m'
bold='\033[1m'
plain='\033[0m'

info() { echo -e "${cyan}[信息]${plain} $*"; }
ok()   { echo -e "${green}[完成]${plain} $*"; }
warn() { echo -e "${yellow}[提示]${plain} $*"; }
die()  { echo -e "${red}[错误]${plain} $*" >&2; exit 1; }

echo -e "${cyan}"
cat <<'BANNER'
   ______      _    _   _   _  ___  ___
  |___  /     | |  | | | | | |/ _ \|_ _|
     / / _  __| |  | |_| | | | | | || |
    / / | |/ _` |  |  _  | | | | | || |
   / /__| | (_| |  | | | | | |_| | || |
  /_____|_|\__,_|  |_| |_|_|\___/|___|

      3X-UI 完整一键安装脚本（含中文菜单）
BANNER
echo -e "${plain}"

# ---------------------------------------------------------------- 基础检查 ---
[[ "${EUID:-$(id -u)}" -eq 0 ]] || die "请使用 root 运行本脚本（例如：curl -Ls <脚本地址> | sudo bash）"

ensure_curl() {
    command -v curl >/dev/null 2>&1 && return 0
    warn "未检测到 curl，尝试自动安装..."
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq && apt-get install -y -qq curl ca-certificates
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y -q curl ca-certificates
    elif command -v yum >/dev/null 2>&1; then
        yum install -y -q curl ca-certificates
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache curl ca-certificates
    elif command -v pacman >/dev/null 2>&1; then
        pacman -Sy --noconfirm curl ca-certificates
    fi
    command -v curl >/dev/null 2>&1 || die "curl 安装失败，请先手动安装 curl 后重试"
}
ensure_curl

# ------------------------------------------------------------ 参数校验 -------
VERSION="${XUI_VERSION:-$DEFAULT_VERSION}"
case "$VERSION" in
    latest)     VERSION_ARG="" ;;
    dev-latest) VERSION_ARG="dev-latest" ;;
    v*)
        [[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "XUI_VERSION 格式无效：${VERSION}（示例：v3.13.0）"
        VERSION_ARG="$VERSION"
        ;;
    *) die "XUI_VERSION 格式无效：${VERSION}（可用：latest、v3.13.0、dev-latest）" ;;
esac

PANEL_PORT="${XUI_PANEL_PORT:-$DEFAULT_PANEL_PORT}"
if ! [[ "$PANEL_PORT" =~ ^[1-9][0-9]{0,4}$ ]] || (( PANEL_PORT > 65535 )); then
    die "XUI_PANEL_PORT 无效：${PANEL_PORT}（应为 1-65535 的整数）"
fi

if [[ -n "${XUI_WEB_BASE_PATH:-}" ]]; then
    XUI_WEB_BASE_PATH="${XUI_WEB_BASE_PATH#/}"
    XUI_WEB_BASE_PATH="${XUI_WEB_BASE_PATH%/}"
fi

# 官方 install.sh 取哪个 git ref：默认统一用 main（脚本向下兼容，通过参数指定版本）
INSTALLER_REF="${XUI_INSTALLER_REF:-main}"
[[ "$INSTALLER_REF" =~ ^[A-Za-z0-9._/-]+$ ]] || die "XUI_INSTALLER_REF 含非法字符：${INSTALLER_REF}"

# ------------------------------------------------------------ 下载安装器 -----
TMP_SCRIPT="$(mktemp /tmp/3x-ui-install.XXXXXX)" || die "无法创建临时文件"
TMP_ZH=""
cleanup() { rm -f "$TMP_SCRIPT" ${TMP_ZH:+"$TMP_ZH"}; }
trap cleanup EXIT

INSTALL_URLS=()
# 优先使用自己 fork 里的 install.sh（fork 同步了上游时与官方一致）
if [[ "$OWNER" != __GITHUB_OWNER__* && -n "$OWNER" ]]; then
    INSTALL_URLS+=("https://raw.githubusercontent.com/${OWNER}/${REPO}/${INSTALLER_REF}/install.sh")
fi
# 回退到上游官方仓库（多个地址互为备份）
INSTALL_URLS+=(
    "https://raw.githubusercontent.com/${UPSTREAM_OWNER}/${UPSTREAM_REPO}/${INSTALLER_REF}/install.sh"
    "https://github.com/${UPSTREAM_OWNER}/${UPSTREAM_REPO}/raw/${INSTALLER_REF}/install.sh"
    "https://cdn.jsdelivr.net/gh/${UPSTREAM_OWNER}/${UPSTREAM_REPO}@${INSTALLER_REF}/install.sh"
)

INSTALLER_URL=""
for u in "${INSTALL_URLS[@]}"; do
    info "尝试下载官方安装器：$u"
    if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 120 -o "$TMP_SCRIPT" "$u" 2>/dev/null \
        && [[ -s "$TMP_SCRIPT" ]] && head -n 1 "$TMP_SCRIPT" | grep -q '^#!'; then
        INSTALLER_URL="$u"
        break
    fi
    warn "下载失败，尝试下一个地址..."
done
[[ -n "$INSTALLER_URL" ]] || die "所有下载地址均失败，请检查服务器能否访问 GitHub 后重试"
ok "安装器已下载（来源：${INSTALLER_URL}）"

# ------------------------------------------------------------ 执行安装 -------
export XUI_NONINTERACTIVE=1
export XUI_PANEL_PORT="$PANEL_PORT"
[[ -n "${XUI_USERNAME:-}" ]] && export XUI_USERNAME
[[ -n "${XUI_PASSWORD:-}" ]] && export XUI_PASSWORD
[[ -n "${XUI_WEB_BASE_PATH:-}" ]] && export XUI_WEB_BASE_PATH
[[ -n "${XUI_DB_TYPE:-}" ]] && export XUI_DB_TYPE
[[ -n "${XUI_SERVER_IP:-}" ]] && export XUI_SERVER_IP

echo
info "安装模式：无人值守（全程无需回车）"
info "目标版本：${VERSION}"
info "面板端口：${PANEL_PORT}"
if [[ -n "${XUI_USERNAME:-}" ]]; then info "面板用户：${XUI_USERNAME}"; else info "面板用户：随机生成"; fi
if [[ -n "${XUI_PASSWORD:-}" ]]; then info "面板密码：${XUI_PASSWORD}"; else info "面板密码：随机生成"; fi
info "数据库  ：${XUI_DB_TYPE:-sqlite}"
echo
info "开始安装，可能需要 1-3 分钟，请耐心等待..."
echo "------------------------------------------------------------"

set +u
if [[ -n "$VERSION_ARG" ]]; then
    bash "$TMP_SCRIPT" "$VERSION_ARG"
    rc=$?
else
    bash "$TMP_SCRIPT"
    rc=$?
fi
echo "------------------------------------------------------------"
[[ "$rc" -eq 0 ]] || die "安装器返回错误（退出码 ${rc}），请查看上方日志后重试"

# ------------------------------------------------- 系统语言设为中文 ---------
setup_locale() {
    [[ "${XUI_SETUP_LOCALE:-1}" == "1" ]] || { info "已跳过中文语言环境设置（XUI_SETUP_LOCALE=0）"; return 0; }
    if [[ "${LANG:-}" == zh_CN* || "${LC_ALL:-}" == zh_CN* ]]; then
        ok "系统语言已是中文环境（LANG=${LANG:-$LC_ALL}）"
        return 0
    fi

    info "设置系统语言为中文（zh_CN.UTF-8）..."
    local locale_ready=0

    if command -v locale-gen >/dev/null 2>&1; then
        # Debian / Ubuntu
        if ! locale -a 2>/dev/null | grep -qi '^zh_CN'; then
            if command -v apt-get >/dev/null 2>&1; then
                DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null 2>&1 || true
                DEBIAN_FRONTEND=noninteractive apt-get install -y -qq locales >/dev/null 2>&1 || true
            fi
            locale-gen zh_CN.UTF-8 >/dev/null 2>&1 || true
        fi
        if locale -a 2>/dev/null | grep -qi '^zh_CN'; then
            if echo 'LANG=zh_CN.UTF-8' > /etc/default/locale 2>/dev/null; then
                grep -q 'LANG=zh_CN.UTF-8' /root/.bashrc 2>/dev/null || echo 'export LANG=zh_CN.UTF-8' >> /root/.bashrc
                locale_ready=1
            fi
        fi
    elif command -v localectl >/dev/null 2>&1; then
        # CentOS / Rocky / Alma 等
        if ! locale -a 2>/dev/null | grep -qi '^zh_CN'; then
            if command -v dnf >/dev/null 2>&1; then
                dnf install -y -q glibc-langpack-zh >/dev/null 2>&1 || true
            elif command -v yum >/dev/null 2>&1; then
                yum install -y -q glibc-langpack-zh >/dev/null 2>&1 || true
            fi
        fi
        if localectl set-locale LANG=zh_CN.UTF-8 >/dev/null 2>&1; then
            :
        else
            echo 'LANG=zh_CN.UTF-8' > /etc/locale.conf 2>/dev/null || true
        fi
        grep -q 'LANG=zh_CN.UTF-8' /root/.bashrc 2>/dev/null || echo 'export LANG=zh_CN.UTF-8' >> /root/.bashrc
        locale_ready=1
    fi

    if [[ "$locale_ready" -eq 1 ]]; then
        export LANG=zh_CN.UTF-8
        ok "系统语言已设为 zh_CN.UTF-8（重新登录 SSH 后生效）"
    else
        warn "未能设置中文语言环境（不影响面板与菜单使用）"
    fi
}

setup_locale

# ------------------------------------------------- 管理菜单替换为中文版 -----
apply_zh_menu() {
    [[ "${XUI_ZH_MENU:-1}" == "1" ]] || { info "已跳过中文管理菜单（XUI_ZH_MENU=0）"; return 0; }
    if [[ ! -f "$XUI_SH" ]]; then
        warn "未找到 ${XUI_SH}，跳过中文菜单替换"
        return 0
    fi

    TMP_ZH="$(mktemp /tmp/x-ui-zh.XXXXXX)" || { warn "无法创建临时文件，跳过中文菜单"; return 0; }
    local zh_urls=(
        "https://raw.githubusercontent.com/${OWNER}/${REPO}/main/${ZH_MENU_NAME}"
        "https://cdn.jsdelivr.net/gh/${OWNER}/${REPO}@main/${ZH_MENU_NAME}"
    )
    local zh_src=""
    for u in "${zh_urls[@]}"; do
        info "下载中文菜单脚本：$u"
        if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 120 -o "$TMP_ZH" "$u" 2>/dev/null \
            && [[ -s "$TMP_ZH" ]] \
            && head -n 1 "$TMP_ZH" | grep -q '^#' \
            && bash -n "$TMP_ZH" 2>/dev/null \
            && grep -q '面板管理脚本' "$TMP_ZH"; then
            zh_src="$u"
            break
        fi
        warn "下载失败，尝试下一个地址..."
    done
    if [[ -z "$zh_src" ]]; then
        warn "中文菜单脚本下载/校验失败，保留原英文菜单（不影响面板使用）"
        return 0
    fi

    if command -v sha256sum >/dev/null 2>&1; then
        local got_sha
        got_sha="$(sha256sum "$TMP_ZH" | awk '{print $1}')"
        if [[ "$got_sha" != "$ZH_MENU_SHA256" ]]; then
            warn "中文菜单脚本哈希不符（期望 ${ZH_MENU_SHA256:0:12}…，实际 ${got_sha:0:12}…），已跳过，避免写入损坏文件"
            return 0
        fi
    fi

    local ts bak
    ts="$(date +%Y%m%d-%H%M%S)"
    bak="${XUI_SH}.bak-en-${ts}"
    cp -a "$XUI_SH" "$bak" 2>/dev/null || true

    if cat "$TMP_ZH" > "$XUI_SH" 2>/dev/null && chmod 755 "$XUI_SH" 2>/dev/null; then
        ok "中文菜单脚本已写入（原版备份：${bak}）"
    else
        warn "写入中文菜单失败，保持原英文菜单"
        return 0
    fi

    # 让 x-ui 命令指向中文脚本（原来是独立副本则先备份，再改成软链）
    if [[ -e "$XUI_BIN" && ! -L "$XUI_BIN" ]]; then
        cp -a "$XUI_BIN" "${XUI_BIN}.bak-en-${ts}" 2>/dev/null || true
    fi
    if ln -sf "$XUI_SH" "$XUI_BIN" 2>/dev/null; then
        ok "x-ui 命令已指向中文菜单（来源：${zh_src}）"
    else
        cp -f "$XUI_SH" "$XUI_BIN" 2>/dev/null && ok "x-ui 命令已替换为中文菜单"
    fi
}

apply_zh_menu

# ------------------------------------------------------------ 结果展示 -------
echo
if [[ -r "$RESULT_FILE" ]]; then
    (
        # shellcheck disable=SC1090
        . "$RESULT_FILE"
        echo -e "${green}${bold}==================== 3X-UI 安装完成 ====================${plain}"
        echo -e "  面板地址 : ${cyan}${XUI_ACCESS_URL:-未知}${plain}"
        echo -e "  用户名   : ${cyan}${XUI_USERNAME:-未知}${plain}"
        echo -e "  密码     : ${cyan}${XUI_PASSWORD:-未知}${plain}"
        echo -e "  管理命令 : ${cyan}x-ui${plain}（输入后回车打开中文管理菜单）"
        echo -e "${green}=======================================================${plain}"
        echo
        echo -e "${yellow}安全提示：首次登录后请及时修改账号密码，并建议在面板设置里开启 HTTPS。${plain}"
        if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
            echo -e "${yellow}检测到 ufw 防火墙已启用，如无法访问面板请先放行端口：ufw allow ${XUI_PANEL_PORT}/tcp${plain}"
        fi
    )
else
    warn "未找到安装结果文件 ${RESULT_FILE}"
    warn "请执行 x-ui settings 查看当前面板地址、用户名与密码。"
fi
