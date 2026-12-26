#!/usr/bin/env bash
# ==============================================================================
#  verify.sh — 验证 my-install.sh（中文完整版）能否正常运行
#              只做静态检查、联网核对与模拟运行，不会真正安装任何东西
#
#  用法：
#    bash verify.sh              # 全部检查（含联网核对）
#    bash verify.sh --offline    # 只做静态检查 + 本地模拟运行
#    bash verify.sh 路径/脚本.sh  # 指定要检查的脚本（同目录需有 x-ui.zh.sh）
#
#  检查内容：
#    [静态]  my-install.sh / x-ui.zh.sh：存在、LF 换行、bash -n、配置与哈希
#    [联网]  raw / jsDelivr 地址是否可下载且与本地哈希一致；上游各回退线路是否可用
#    [模拟]  桩 curl + 桩 locale + 假安装器，覆盖 13 组分支场景
# ==============================================================================

set -u

# 兼容两种运行方式：bash verify.sh 与 bash <(curl -Ls .../verify.sh)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)" || SCRIPT_DIR=""
[[ -n "$SCRIPT_DIR" ]] || SCRIPT_DIR="$PWD"
if [[ -f "$SCRIPT_DIR/my-install.sh" ]]; then
    TARGET="$SCRIPT_DIR/my-install.sh"
elif [[ -f "$PWD/my-install.sh" ]]; then
    TARGET="$PWD/my-install.sh"
else
    TARGET="$SCRIPT_DIR/my-install.sh"
fi
ZH_LOCAL=""
OFFLINE=0
for arg in "$@"; do
    case "$arg" in
        --offline) OFFLINE=1 ;;
        -h|--help) sed -n '2,16p' "${BASH_SOURCE[0]:-$0}"; exit 0 ;;
        *) TARGET="$arg" ;;
    esac
done
if [[ -f "$(dirname "$TARGET")/x-ui.zh.sh" ]]; then ZH_LOCAL="$(dirname "$TARGET")/x-ui.zh.sh"
elif [[ -f "$PWD/x-ui.zh.sh" ]]; then ZH_LOCAL="$PWD/x-ui.zh.sh"; fi

PASS=0; FAIL=0; WARN=0
pass() { PASS=$((PASS+1)); echo -e "  \033[0;32m[PASS]\033[0m $*"; }
fail() { FAIL=$((FAIL+1)); echo -e "  \033[0;31m[FAIL]\033[0m $*"; }
warn() { WARN=$((WARN+1)); echo -e "  \033[0;33m[WARN]\033[0m $*"; }
section() { echo; echo -e "\033[1;36m==== $* ====\033[0m"; }

# 联网下载：默认走环境代理，失败时尝试本机系统代理 127.0.0.1:17891
fetch() { # fetch <url> <outfile> -> 输出 HTTP 状态码
    local url="$1" out="$2" code
    code="$(curl -sL --max-time 25 -o "$out" -w '%{http_code}' "$url" 2>/dev/null || true)"
    if [[ "$code" != "200" ]]; then
        local code2
        code2="$(curl -sL --max-time 25 -x http://127.0.0.1:17891 -o "$out" -w '%{http_code}' "$url" 2>/dev/null || true)"
        [[ "$code2" == "200" ]] && code="200"
    fi
    echo "$code"
}
sha() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }

# ============================================================== 一、静态检查 ==
section "静态检查：$TARGET"

if [[ ! -f "$TARGET" ]]; then
    echo "  [FAIL] 文件不存在：$TARGET"; exit 1
fi
if [[ -s "$TARGET" ]]; then pass "my-install.sh 存在，$(wc -c < "$TARGET") 字节，$(wc -l < "$TARGET") 行"; else fail "my-install.sh 为空"; fi

if head -n 1 "$TARGET" | grep -q '^#!/usr/bin/env bash$'; then pass "首行 shebang 为 #!/usr/bin/env bash"; else fail "首行 shebang 不正确"; fi

if grep -q $'\r' "$TARGET"; then fail "my-install.sh 含 CRLF 换行（Linux 上会报错）"; else pass "my-install.sh 换行符为 LF"; fi

if bash -n "$TARGET" 2>/tmp/verify_syntax_err.$$; then pass "my-install.sh 通过 bash -n 语法检查"; else fail "my-install.sh 语法错误：$(cat /tmp/verify_syntax_err.$$)"; fi
rm -f /tmp/verify_syntax_err.$$

OWNER_VAL="$(grep -E '^OWNER=' "$TARGET" | head -1 | cut -d= -f2- | tr -d '"'"'" )"
REPO_VAL="$(grep -E '^REPO=' "$TARGET" | head -1 | cut -d= -f2- | tr -d '"'"'" )"
PORT_VAL="$(grep -E '^DEFAULT_PANEL_PORT=' "$TARGET" | head -1 | cut -d= -f2- | tr -d '"'"'" )"
VER_VAL="$(grep -E '^DEFAULT_VERSION=' "$TARGET" | head -1 | cut -d= -f2- | tr -d '"'"'" )"
SHA_VAL="$(grep -E '^ZH_MENU_SHA256=' "$TARGET" | head -1 | cut -d= -f2- | tr -d '"'"'" )"
if [[ -n "$OWNER_VAL" && "$OWNER_VAL" != __GITHUB_OWNER__* ]]; then pass "OWNER 已填好：$OWNER_VAL"; else fail "OWNER 未替换：$OWNER_VAL"; fi
if [[ "$REPO_VAL" == "3x-ui" ]]; then pass "REPO = $REPO_VAL"; else warn "REPO 为 $REPO_VAL（预期 3x-ui）"; fi
if [[ "$PORT_VAL" =~ ^[0-9]+$ ]] && (( PORT_VAL >= 1 && PORT_VAL <= 65535 )); then pass "DEFAULT_PANEL_PORT = $PORT_VAL"; else fail "DEFAULT_PANEL_PORT 无效：$PORT_VAL"; fi
if [[ "$VER_VAL" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then pass "DEFAULT_VERSION = $VER_VAL"; else fail "DEFAULT_VERSION 无效：$VER_VAL"; fi

for kw in 'EUID' 'XUI_NONINTERACTIVE=1' 'install-result.env' 'XUI_PANEL_PORT' 'cdn.jsdelivr.net' \
          'raw.githubusercontent.com' 'x-ui.zh.sh' 'setup_locale' 'apply_zh_menu' 'zh_CN.UTF-8' \
          '/etc/default/locale' '面板管理脚本'; do
    if grep -q -- "$kw" "$TARGET"; then pass "包含关键逻辑：$kw"; else fail "缺少关键逻辑：$kw"; fi
done

# ---- 中文菜单脚本静态检查 ----
if [[ -n "$ZH_LOCAL" && -f "$ZH_LOCAL" ]]; then
    pass "本地存在 x-ui.zh.sh（$(wc -c < "$ZH_LOCAL") 字节）"
    if grep -q $'\r' "$ZH_LOCAL"; then fail "x-ui.zh.sh 含 CRLF 换行"; else pass "x-ui.zh.sh 换行符为 LF"; fi
    if bash -n "$ZH_LOCAL" 2>/dev/null; then pass "x-ui.zh.sh 通过 bash -n 语法检查"; else fail "x-ui.zh.sh 语法错误"; fi
    if grep -q '面板管理脚本' "$ZH_LOCAL" && grep -q '请输入选项编号' "$ZH_LOCAL"; then pass "x-ui.zh.sh 确为中文菜单版（含标题与中文提示语）"; else fail "x-ui.zh.sh 不含中文菜单标记"; fi
    if grep -qE '^[0-9]+:[[:space:]]*$' /dev/null 2>/dev/null; then :; fi
    ZH_SHA="$(sha "$ZH_LOCAL")"
    if [[ -n "$SHA_VAL" && "$ZH_SHA" == "$SHA_VAL" ]]; then pass "x-ui.zh.sh 的 SHA-256 与 my-install.sh 中固定值一致（${ZH_SHA:0:16}…）"
    else fail "x-ui.zh.sh 哈希与 ZH_MENU_SHA256 不一致（本地 ${ZH_SHA:0:12}… / 脚本 ${SHA_VAL:0:12}…）——改了中文脚本请同步更新脚本里的哈希"; fi
else
    fail "未找到 x-ui.zh.sh（应与 my-install.sh 放在同一目录）"
fi

if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -S warning "$TARGET" >/tmp/verify_sc.$$ 2>&1; then pass "shellcheck 无 warning 及以上问题"; else warn "shellcheck 提示（非致命）：$(head -3 /tmp/verify_sc.$$ | tr '\n' ' ')"; fi
    rm -f /tmp/verify_sc.$$
else
    warn "本机未安装 shellcheck，跳过该项"
fi

# ============================================================== 二、联网核对 ==
if [[ "$OFFLINE" -eq 0 ]]; then
    section "联网核对：脚本地址、中文菜单与上游回退线路"
    LOCAL_SHA="$(sha "$TARGET")"
    LOCAL_ZH_SHA="$( [[ -n "$ZH_LOCAL" ]] && sha "$ZH_LOCAL" || echo none )"
    TMPD="$(mktemp -d /tmp/verify-net.XXXXXX)"

    # 1) my-install.sh 两个入口
    RAW_FORK="https://raw.githubusercontent.com/${OWNER_VAL}/${REPO_VAL}/main/my-install.sh"
    CDN_FORK="https://cdn.jsdelivr.net/gh/${OWNER_VAL}/${REPO_VAL}@main/my-install.sh"
    c="$(fetch "$RAW_FORK" "$TMPD/raw_install.sh")"
    if [[ "$c" == "200" && -s "$TMPD/raw_install.sh" ]]; then
        if [[ "$(sha "$TMPD/raw_install.sh")" == "$LOCAL_SHA" ]]; then pass "my-install.sh raw 地址 200 且与本地一致：$RAW_FORK"
        else warn "my-install.sh raw 可访问但内容与本地不同（远端可能还是旧版）"; fi
    else fail "my-install.sh raw 不可用（HTTP $c）：$RAW_FORK"; fi
    c="$(fetch "$CDN_FORK" "$TMPD/cdn_install.sh")"
    if [[ "$c" == "200" && -s "$TMPD/cdn_install.sh" ]]; then
        if [[ "$(sha "$TMPD/cdn_install.sh")" == "$LOCAL_SHA" ]]; then pass "my-install.sh jsDelivr 地址 200 且与本地一致：$CDN_FORK"
        else warn "my-install.sh jsDelivr 可访问但内容与本地不同"; fi
    else fail "my-install.sh jsDelivr 不可用（HTTP $c）：$CDN_FORK"; fi

    # 2) x-ui.zh.sh 两个入口
    RAW_ZH="https://raw.githubusercontent.com/${OWNER_VAL}/${REPO_VAL}/main/x-ui.zh.sh"
    CDN_ZH="https://cdn.jsdelivr.net/gh/${OWNER_VAL}/${REPO_VAL}@main/x-ui.zh.sh"
    c="$(fetch "$RAW_ZH" "$TMPD/raw_zh.sh")"
    if [[ "$c" == "200" && -s "$TMPD/raw_zh.sh" ]]; then
        if [[ "$(sha "$TMPD/raw_zh.sh")" == "$LOCAL_ZH_SHA" ]]; then pass "x-ui.zh.sh raw 地址 200 且哈希与本地一致：$RAW_ZH"
        else fail "x-ui.zh.sh raw 内容与本地不一致（哈希不同，脚本安装时会跳过中文菜单）"; fi
    else fail "x-ui.zh.sh raw 不可用（HTTP $c）：$RAW_ZH"; fi
    c="$(fetch "$CDN_ZH" "$TMPD/cdn_zh.sh")"
    if [[ "$c" == "200" && -s "$TMPD/cdn_zh.sh" ]]; then
        if [[ "$(sha "$TMPD/cdn_zh.sh")" == "$LOCAL_ZH_SHA" ]]; then pass "x-ui.zh.sh jsDelivr 地址 200 且哈希与本地一致：$CDN_ZH"
        else fail "x-ui.zh.sh jsDelivr 内容与本地不一致"; fi
    else fail "x-ui.zh.sh jsDelivr 不可用（HTTP $c）：$CDN_ZH"; fi

    # 3) 官方安装器 4 条线路
    URLS=(
        "fork|https://raw.githubusercontent.com/${OWNER_VAL}/${REPO_VAL}/main/install.sh"
        "upstream|https://raw.githubusercontent.com/MHSanaei/3x-ui/main/install.sh"
        "github-raw|https://github.com/MHSanaei/3x-ui/raw/main/install.sh"
        "jsdelivr|https://cdn.jsdelivr.net/gh/MHSanaei/3x-ui@main/install.sh"
    )
    for item in "${URLS[@]}"; do
        label="${item%%|*}"; url="${item#*|}"
        out="$TMPD/inst_$label.sh"
        c="$(fetch "$url" "$out")"
        if [[ "$c" == "200" && -s "$out" && "$(head -n 1 "$out")" == '#!'* ]]; then pass "安装器线路 $label 可用（HTTP 200，$(wc -c < "$out") 字节）：$url"
        else fail "安装器线路 $label 不可用（HTTP $c）：$url"; fi
    done
    rm -rf "$TMPD"
else
    section "联网核对：--offline 已跳过"
fi

# ============================================================== 三、模拟运行 ==
section "模拟运行：桩 curl + 桩 locale + 假安装器（不改动本机任何真实配置）"

WORK="$(mktemp -d /tmp/verify-run.XXXXXX)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
mkdir -p "$WORK/bin"

# 假安装器：记录收到的参数与环境变量后直接退出
cat > "$WORK/payload-install.sh" <<'EOF'
#!/usr/bin/env bash
{
    printf 'ARGS:%s\n' "$*"
    printf 'ENV:NONINTERACTIVE=%s PORT=%s USER=%s PASS=%s BASE=%s DB=%s IP=%s\n' \
        "${XUI_NONINTERACTIVE:-}" "${XUI_PANEL_PORT:-}" "${XUI_USERNAME:-}" "${XUI_PASSWORD:-}" \
        "${XUI_WEB_BASE_PATH:-}" "${XUI_DB_TYPE:-}" "${XUI_SERVER_IP:-}"
} >> "$MOCK_INSTALL_LOG"
exit "${MOCK_INSTALL_EXIT:-0}"
EOF

# 中文菜单“下载内容”：优先用真实 x-ui.zh.sh（这样哈希校验也能真实验证）；缺失时用最小假文件
if [[ -n "$ZH_LOCAL" && -f "$ZH_LOCAL" ]]; then
    cp "$ZH_LOCAL" "$WORK/payload-zh.sh"
else
    printf '#!/usr/bin/env bash\n# 面板管理脚本 假文件\nMOCK_ZH_MENU=1\n' > "$WORK/payload-zh.sh"
fi
PAYLOAD_ZH_SHA="$(sha "$WORK/payload-zh.sh")"

# 桩 curl：记录 URL；按 CURL_FAIL_PATTERNS 失败；按 URL 后缀返回对应假文件
cat > "$WORK/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=""; url=""
while (($#)); do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        --retry|--retry-delay|--connect-timeout|--max-time) shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
printf '%s\n' "$url" >> "$CURL_LOG"
for pat in ${CURL_FAIL_PATTERNS:-}; do
    case "$url" in *"$pat"*) exit 22 ;; esac
done
if [[ -n "$out" ]]; then
    case "$url" in
        *x-ui.zh.sh*) cat "$CURL_STUB_ZH" > "$out" ;;
        *)            cat "$CURL_STUB_INSTALL" > "$out" ;;
    esac
fi
exit 0
EOF

# 桩 locale / locale-gen / apt-get：模拟 Debian 系生成中文语言包，不碰真实系统文件
cat > "$WORK/bin/locale" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-a" ]]; then
    echo C; echo C.UTF-8; echo en_US.utf8
    [[ -f "$LOCALE_STATE" ]] && echo "zh_CN.utf8"
    exit 0
fi
echo "LANG=${LANG:-}"
EOF
cat > "$WORK/bin/locale-gen" <<'EOF'
#!/usr/bin/env bash
: > "$LOCALE_STATE"
echo "stub locale-gen $*" >> "$STUB_LOG"
exit 0
EOF
cat > "$WORK/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
echo "stub apt-get $*" >> "$STUB_LOG"
exit 0
EOF
chmod +x "$WORK/bin/curl" "$WORK/bin/locale" "$WORK/bin/locale-gen" "$WORK/bin/apt-get"

# 生成“可模拟副本”：绕过 root 检查、把系统路径改到临时目录、哈希换成假脚本的哈希；其余一字不改
MOCK="$WORK/mock.sh"
awk -v work="$WORK" -v zhsha="$PAYLOAD_ZH_SHA" '
    /EUID/ && /-eq 0/ { print "true  # [verify] 模拟副本绕过 root 检查"; next }
    /^ZH_MENU_SHA256=/ { print "ZH_MENU_SHA256=\"" zhsha "\""; next }
    {
        gsub("/etc/x-ui/install-result.env", work "/result.env")
        gsub("/etc/default/locale", work "/etc_default_locale")
        gsub("/etc/locale.conf", work "/etc_locale_conf")
        gsub("/root/.bashrc", work "/root_bashrc")
        gsub("/usr/local/x-ui", work "/xui")
        gsub("/usr/bin/x-ui", work "/bin_x-ui")
        print
    }
' "$TARGET" > "$MOCK"
if bash -n "$MOCK"; then pass "模拟副本生成成功（仅替换 root 检查、系统路径与中文脚本哈希）"; else fail "模拟副本语法错误"; fi

# 每次运行前把“目标机器状态”恢复成全新安装环境
reset_env() {
    rm -rf "$WORK/xui" "$WORK/bin_x-ui" "$WORK/bin_x-ui.bak-en-"* \
           "$WORK/root_bashrc" "$WORK/etc_default_locale" "$WORK/etc_locale_conf" \
           "$WORK/result.env" "$WORK/locale_state" "$WORK/stub.log"
    mkdir -p "$WORK/xui"
    printf '#!/usr/bin/env bash\necho ORIGINAL_EN_MENU\n' > "$WORK/xui/x-ui.sh"; chmod 755 "$WORK/xui/x-ui.sh"
    cp "$WORK/xui/x-ui.sh" "$WORK/bin_x-ui"   # 模拟真实机器上 /usr/bin/x-ui 是一份独立副本
}
write_result() {
    cat > "$WORK/result.env" <<'EOF'
XUI_ACCESS_URL="http://203.0.113.10:54321/abcdef"
XUI_PANEL_PORT="54321"
XUI_USERNAME="mockuser"
XUI_PASSWORD="mockpass123"
EOF
}

OUT="$WORK/out.txt"
CURL_LOG="$WORK/curl.log"; INST_LOG="$WORK/inst.log"; STUB_LOG="$WORK/stub.log"; LOCALE_STATE="$WORK/locale_state"
export CURL_LOG INST_LOG STUB_LOG LOCALE_STATE \
       CURL_STUB_INSTALL="$WORK/payload-install.sh" CURL_STUB_ZH="$WORK/payload-zh.sh" \
       MOCK_INSTALL_LOG="$WORK/inst.log"
rc=0
# run_mock <失败URL模式> <安装器退出码> [额外 env 赋值...]
run_mock() {
    local failpat="$1" instexit="$2"; shift 2
    : > "$CURL_LOG"; : > "$INST_LOG"; : > "$OUT"
    env LANG=en_US.UTF-8 LC_ALL= PATH="$WORK/bin:$PATH" CURL_FAIL_PATTERNS="$failpat" MOCK_INSTALL_EXIT="$instexit" "$@" \
        bash "$MOCK" > "$OUT" 2>&1
    rc=$?
}
out_has() { grep -qF -- "$1" "$OUT"; }

# T1 非 root 直接拒绝（对原脚本执行，立刻退出，无副作用）
reset_env
bash "$TARGET" > "$OUT" 2>&1; rc=$?
if [[ "$rc" -ne 0 ]] && out_has "请使用 root"; then pass "T1 非 root 运行时正确拒绝并提示（rc=$rc）"; else fail "T1 非 root 检查未生效（rc=$rc）"; fi

# T2 默认完整流程：v3.13.0 + 54321 + fork 安装器 + 中文 locale + 中文菜单
reset_env; write_result
run_mock "" 0
if [[ "$rc" -eq 0 ]] && out_has "==================== 3X-UI 安装完成 ====================" \
   && out_has "http://203.0.113.10:54321/abcdef" && out_has "mockuser" && out_has "打开中文管理菜单"; then
    pass "T2 默认安装：退出 0，结果区正确展示地址/用户名/密码"
else fail "T2 默认安装异常（rc=$rc）：$(tail -3 "$OUT" | tr '\n' ' ')"; fi
if [[ "$(sed -n '1p' "$CURL_LOG")" == "https://raw.githubusercontent.com/${OWNER_VAL}/${REPO_VAL}/main/install.sh" \
   && "$(sed -n '2p' "$CURL_LOG")" == "https://raw.githubusercontent.com/${OWNER_VAL}/${REPO_VAL}/main/x-ui.zh.sh" ]]; then
    pass "T2 下载顺序正确：先 fork 安装器，再 fork 中文菜单脚本"
else fail "T2 下载顺序异常：$(tr '\n' ' ' < "$CURL_LOG")"; fi
if grep -qF "ENV:NONINTERACTIVE=1 PORT=54321" "$INST_LOG" && grep -qF "ARGS:" "$INST_LOG" \
   && [[ "$(sed -n 's/^ARGS://p' "$INST_LOG")" == "v3.13.0" ]]; then
    pass "T2 传给安装器的环境正确：无人值守、端口 54321、版本参数 v3.13.0"
else fail "T2 环境/参数异常：$(tr '\n' ' ' < "$INST_LOG")"; fi
if grep -q "面板管理脚本" "$WORK/xui/x-ui.sh" && [[ -e "$WORK/bin_x-ui" ]] && ls "$WORK"/xui/x-ui.sh.bak-en-* >/dev/null 2>&1; then
    pass "T2 中文菜单已替换：x-ui.sh 已更新、原版有备份、/usr/bin/x-ui 已就位"
else fail "T2 中文菜单替换未完成"; fi
if [[ "$(cat "$WORK/etc_default_locale" 2>/dev/null)" == "LANG=zh_CN.UTF-8" ]] \
   && grep -q "export LANG=zh_CN.UTF-8" "$WORK/root_bashrc" 2>/dev/null \
   && grep -q "stub locale-gen zh_CN.UTF-8" "$STUB_LOG"; then
    pass "T2 中文 locale 已设置：/etc/default/locale 写入、/root/.bashrc 追加、调用了 locale-gen"
else fail "T2 locale 设置未生效"; fi

# T3 指定版本 v3.12.0：安装器仍从 main 下载，但版本参数为 v3.12.0
reset_env; write_result
run_mock "" 0 XUI_VERSION=v3.12.0
if [[ "$rc" -eq 0 ]] && [[ "$(sed -n 's/^ARGS://p' "$INST_LOG")" == "v3.12.0" ]] && [[ "$(sed -n '1p' "$CURL_LOG")" == *"/main/install.sh" ]]; then
    pass "T3 指定版本 v3.12.0：安装器取 main、版本参数为 v3.12.0"
else fail "T3 版本参数处理异常（rc=$rc）：$(tr '\n' ' ' < "$CURL_LOG") | $(tr '\n' ' ' < "$INST_LOG")"; fi

# T4 fork 全部不可达 → 安装器回退上游成功；中文菜单下载失败则降级保留英文菜单
reset_env; write_result
run_mock "${OWNER_VAL}" 0
if [[ "$rc" -eq 0 ]] && out_has "来源：https://raw.githubusercontent.com/MHSanaei/3x-ui/main/install.sh"; then
    pass "T4 fork 地址失败时安装器自动回退到上游 raw 并标明来源"
else fail "T4 安装器回退异常（rc=$rc）：$(tr '\n' ' ' < "$CURL_LOG")"; fi
if out_has "保留原英文菜单" && grep -q "ORIGINAL_EN_MENU" "$WORK/xui/x-ui.sh"; then
    pass "T4 中文菜单下载失败时安全降级：保留英文菜单且整体仍成功（rc=0）"
else fail "T4 中文菜单降级逻辑异常（rc=$rc）"; fi

# T5 全部安装器线路失败 → 明确报错退出，且不改 locale / 菜单
reset_env
run_mock "install.sh" 0
if [[ "$rc" -ne 0 ]] && out_has "所有下载地址均失败" && [[ "$(wc -l < "$CURL_LOG")" -eq 4 ]] \
   && [[ ! -f "$WORK/etc_default_locale" ]] && grep -q "ORIGINAL_EN_MENU" "$WORK/xui/x-ui.sh"; then
    pass "T5 4 条安装器线路全部失败时正确报错退出，且不修改系统"
else fail "T5 全部失败分支异常（rc=$rc，请求 $(wc -l < "$CURL_LOG") 次）"; fi

# T6 非法端口：下载前拦截
reset_env
run_mock "" 0 XUI_PANEL_PORT=99999
if [[ "$rc" -ne 0 ]] && out_has "XUI_PANEL_PORT 无效" && [[ ! -s "$CURL_LOG" ]]; then pass "T6 非法端口 99999 被拦截（rc=$rc，未发起下载）"; else fail "T6 端口校验异常（rc=$rc）"; fi

# T7 非法版本：下载前拦截
reset_env
run_mock "" 0 XUI_VERSION=abc
if [[ "$rc" -ne 0 ]] && out_has "XUI_VERSION 格式无效" && [[ ! -s "$CURL_LOG" ]]; then pass "T7 非法版本号 abc 被拦截（rc=$rc，未发起下载）"; else fail "T7 版本校验异常（rc=$rc）"; fi

# T8 安装器自身失败：不继续改 locale / 菜单
reset_env
run_mock "" 3
if [[ "$rc" -ne 0 ]] && out_has "安装器返回错误（退出码 3）" && [[ "$(wc -l < "$CURL_LOG")" -eq 1 ]] \
   && [[ ! -f "$WORK/etc_default_locale" ]] && grep -q "ORIGINAL_EN_MENU" "$WORK/xui/x-ui.sh"; then
    pass "T8 安装器失败时立即退出（rc=$rc），不修改 locale 与菜单"
else fail "T8 安装器失败分支异常（rc=$rc）"; fi

# T9 无结果文件：warn 提示，整体仍退出 0
reset_env
run_mock "" 0
if [[ "$rc" -eq 0 ]] && out_has "未找到安装结果文件" && out_has "x-ui settings"; then pass "T9 无结果文件时给出提示并正常结束（rc=0）"; else fail "T9 无结果文件分支异常（rc=$rc）"; fi

# T10 环境变量透传（含 Web 根路径去首尾斜杠）
reset_env; write_result
run_mock "" 0 XUI_USERNAME=admin XUI_PASSWORD='p@ss w0rd' XUI_WEB_BASE_PATH=/panel/ XUI_DB_TYPE=postgres XUI_SERVER_IP=1.2.3.4
if [[ "$rc" -eq 0 ]] && grep -qF "USER=admin PASS=p@ss w0rd BASE=panel DB=postgres IP=1.2.3.4" "$INST_LOG"; then
    pass "T10 用户名/密码/根路径（/panel/ → panel）/数据库/IP 均正确透传"
else fail "T10 环境变量透传异常：$(tr '\n' ' ' < "$INST_LOG")"; fi

# T11 XUI_SETUP_LOCALE=0：跳过语言设置
reset_env; write_result
run_mock "" 0 XUI_SETUP_LOCALE=0
if [[ "$rc" -eq 0 ]] && out_has "已跳过中文语言环境设置" && [[ ! -f "$WORK/etc_default_locale" ]]; then
    pass "T11 XUI_SETUP_LOCALE=0 时跳过语言设置，其余流程正常"
else fail "T11 跳过 locale 分支异常（rc=$rc）"; fi

# T12 XUI_ZH_MENU=0：跳过中文菜单
reset_env; write_result
run_mock "" 0 XUI_ZH_MENU=0
if [[ "$rc" -eq 0 ]] && out_has "已跳过中文管理菜单" && grep -q "ORIGINAL_EN_MENU" "$WORK/xui/x-ui.sh" \
   && [[ ! "$(grep -c x-ui.zh.sh "$CURL_LOG")" -gt 0 ]]; then
    pass "T12 XUI_ZH_MENU=0 时跳过中文菜单，不下载 x-ui.zh.sh，保留原菜单"
else fail "T12 跳过中文菜单分支异常（rc=$rc）"; fi

# T13 已是中文环境：不重复写入 locale 配置
reset_env; write_result
run_mock "" 0 LANG=zh_CN.UTF-8
if [[ "$rc" -eq 0 ]] && out_has "系统语言已是中文环境" && [[ ! -f "$WORK/etc_default_locale" ]] \
   && grep -q "面板管理脚本" "$WORK/xui/x-ui.sh"; then
    pass "T13 已是 zh_CN 环境时跳过写入，同时中文菜单仍正常替换"
else fail "T13 已中文分支异常（rc=$rc）"; fi

# ============================================================== 汇总 =========
echo
echo -e "\033[1m================ 汇总：PASS=$PASS  FAIL=$FAIL  WARN=$WARN ================\033[0m"
if [[ "$FAIL" -eq 0 ]]; then
    echo "结论：脚本通过全部检查。"
    exit 0
else
    echo "结论：存在 $FAIL 项失败，请按上方 [FAIL] 项修复。"
    exit 1
fi
