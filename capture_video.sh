#!/usr/bin/env bash
# ============================================================
# 视频抓取工具 — 通用版
#   通过 mitmproxy 系统代理抓取任意来源播放的视频直链，
#   支持微信小程序、浏览器网页、桌面应用等。
#
# 用法:
#   ./capture_video.sh                        # 通用模式，抓任意来源
#   ./capture_video.sh -w                     # 微信小程序模式（自动加 UA/Referer）
#   ./capture_video.sh -w ~/Desktop/videos    # 指定输出目录
#   ./capture_video.sh --browser              # 浏览器模式（自动加浏览器 UA）
#   ./capture_video.sh -s "抖音"              # 自定义来源标签
#   ./capture_video.sh -p 9090               # 自定义代理端口
#
# 前置条件（仅需一次）:
#   首次运行会自动检测并引导你完成：
#   1. brew install mitmproxy
#   2. 安装 mitmproxy CA 证书到系统钥匙串
# ============================================================
set -euo pipefail

############################################
# 参数解析
############################################
SOURCE="通用"
MODE="generic"
OUTDIR=""
PROXY_PORT="${MITM_PORT:-8082}"

usage() {
    sed -n '/^# 用法:/,/^$/p' "$0" | sed 's/^# //'
    echo ""
    echo "选项:"
    echo "  -w, --wechat     微信小程序模式（自动匹配微信 UA / Referer）"
    echo "  -b, --browser    浏览器模式（自动匹配浏览器 UA）"
    echo "  -s, --source TAG 自定义来源标签（仅影响提示文字）"
    echo "  -p, --port PORT  代理端口（默认 8082）"
    echo "  -h, --help       显示帮助"
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -w|--wechat)
            MODE="wechat"; SOURCE="微信小程序"
            shift ;;
        -b|--browser)
            MODE="browser"; SOURCE="浏览器网页"
            shift ;;
        -s|--source)
            SOURCE="$2"; shift 2 ;;
        -p|--port)
            PROXY_PORT="$2"; shift 2 ;;
        -h|--help)
            usage ;;
        -*)
            echo "未知选项: $1" && exit 1 ;;
        *)
            OUTDIR="$1"; shift ;;
    esac
done

OUTDIR="${OUTDIR:-$HOME/Downloads/captured_videos}"

############################################
# 根据模式预设请求头
############################################
# 这些是下载时用的默认头，抓包阶段无所谓
case "$MODE" in
    wechat)
        DEFAULT_REFERER="https://servicewechat.com/"
        DEFAULT_UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/132.0.0.0 Safari/537.36 MicroMessenger/7.0.20.1781(0x6700143B) NetType/WIFI MiniProgramEnv/Mac MacWechat/WMPF MacWechat/3.8.7(0x13080712) UnifiedPCMacWechat(0xf2641934) XWEB/19824"
        HINT="请在微信小程序中逐个播放视频"
        ;;
    browser)
        DEFAULT_REFERER=""
        DEFAULT_UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/132.0.0.0 Safari/537.36"
        HINT="请在浏览器中逐个播放视频"
        ;;
    *)
        DEFAULT_REFERER=""
        DEFAULT_UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/132.0.0.0 Safari/537.36"
        HINT="请播放你要抓取的视频（微信小程序 / 浏览器 / 桌面应用均可）"
        ;;
esac

############################################
# 内部变量
############################################
FLOW_FILE="/tmp/mitm_flows_$(date +%Y%m%d_%H%M%S).flow"
CERT_FILE="$HOME/.mitmproxy/mitmproxy-ca-cert.pem"
MITMDUMP_PID=""

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

cleanup() {
    echo -e "\n${YELLOW}[清理]${NC} 恢复网络设置..."
    if [ -n "${ACTIVE_SERVICE:-}" ]; then
        networksetup -setwebproxystate "$ACTIVE_SERVICE" off 2>/dev/null || true
        networksetup -setsecurewebproxystate "$ACTIVE_SERVICE" off 2>/dev/null || true
    fi
    if [ -n "$MITMDUMP_PID" ] && kill -0 "$MITMDUMP_PID" 2>/dev/null; then
        kill "$MITMDUMP_PID" 2>/dev/null || true
        echo -e "${GREEN}  ✓${NC} mitmdump 已停止"
    fi
    echo -e "${GREEN}  ✓${NC} 系统代理已关闭"
}
trap cleanup EXIT INT TERM

############################################
# 0. 检测活跃网络接口
############################################
detect_network_service() {
    local services
    services=$(networksetup -listallnetworkservices | tail -n +2 | sed 's/^\*//')

    for svc in $services; do
        case "$svc" in
            Wi-Fi|"Wi-Fi") ACTIVE_SERVICE="$svc"; return 0 ;;
        esac
    done

    for svc in $services; do
        case "$svc" in
            *Ethernet*|*USB*LAN*|*Thunderbolt*)
                ACTIVE_SERVICE="$svc"; return 0 ;;
        esac
    done

    ACTIVE_SERVICE=$(echo "$services" | head -1)
}

detect_network_service

############################################
# 0. 检查 & 安装 mitmproxy
############################################
check_mitmproxy() {
    if command -v mitmdump &>/dev/null; then
        return 0
    fi

    echo -e "${YELLOW}[初始化]${NC} mitmproxy 未安装"

    if ! command -v brew &>/dev/null; then
        echo -e "${RED}[错误]${NC} 需要 Homebrew，请先安装:"
        echo "  /bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
        exit 1
    fi

    echo -n "是否自动安装? [Y/n] "
    read -r ans
    if [[ "$ans" =~ ^[Nn] ]]; then
        echo "请手动运行: brew install mitmproxy"
        exit 1
    fi

    echo -e "${YELLOW}  安装 mitmproxy...${NC}"
    brew install mitmproxy || {
        echo -e "${RED}[错误]${NC} 安装失败，请手动尝试: brew install mitmproxy"
        exit 1
    }
    echo -e "${GREEN}  ✓${NC} mitmproxy 安装完成"
}

############################################
# 0. 检查 & 安装 CA 证书
############################################
check_cert() {
    if [ ! -f "$CERT_FILE" ]; then
        echo -e "${YELLOW}[初始化]${NC} 生成 CA 证书..."
        mitmdump --listen-port "$PROXY_PORT" &
        local pid=$!
        sleep 3
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi

    if [ ! -f "$CERT_FILE" ]; then
        echo -e "${RED}[错误]${NC} 证书文件未生成: $CERT_FILE"
        exit 1
    fi

    if security find-certificate -c mitmproxy /Library/Keychains/System.keychain &>/dev/null; then
        echo -e "${GREEN}  ✓${NC} CA 证书已在系统钥匙串中"
        return 0
    fi

    if security find-certificate -c mitmproxy "$HOME/Library/Keychains/login.keychain-db" &>/dev/null; then
        echo -e "${YELLOW}  ⚠${NC} 证书仅在登录钥匙串中，需要添加到系统钥匙串"
    else
        echo -e "${YELLOW}[初始化]${NC} 安装 CA 证书到登录钥匙串..."
        security add-trusted-cert -d -r trustRoot \
            -k "$HOME/Library/Keychains/login.keychain-db" "$CERT_FILE" 2>/dev/null || true
    fi

    echo ""
    echo -e "${CYAN}============================================"
    echo "  需要安装证书到系统钥匙串（需输入密码）"
    echo -e "============================================${NC}"
    echo ""
    echo "请复制运行下面这条命令："
    echo ""
    echo -e "  ${BOLD}sudo security add-trusted-cert -d -r trustRoot \\"
    echo "    -k /Library/Keychains/System.keychain \\"
    echo -e "    $CERT_FILE${NC}"
    echo ""

    read -r -p "运行完成后按回车继续..."

    if security find-certificate -c mitmproxy /Library/Keychains/System.keychain &>/dev/null; then
        echo -e "${GREEN}  ✓${NC} 系统证书安装成功"
    else
        echo -e "${RED}[错误]${NC} 系统证书未安装，无法抓取 HTTPS 流量"
        echo "请确认已运行上面的 sudo 命令"
        exit 1
    fi
}

############################################
# 0. 检查端口
############################################
check_port() {
    while lsof -i ":$PROXY_PORT" &>/dev/null; do
        echo -e "${YELLOW}[提示]${NC} 端口 $PROXY_PORT 已被占用 → 尝试 $((PROXY_PORT + 1))"
        PROXY_PORT=$((PROXY_PORT + 1))
    done
}

############################################
# 主流程
############################################
echo -e "${CYAN}============================================"
echo "  视频抓取工具 v2.0"
echo -e "============================================${NC}"
echo ""

check_mitmproxy
check_cert
check_port

echo ""
echo -e "抓取来源: ${GREEN}$SOURCE${NC}"
echo -e "输出目录: ${GREEN}$OUTDIR${NC}"
echo -e "网络接口: ${GREEN}$ACTIVE_SERVICE${NC}"
echo -e "代理端口: ${GREEN}$PROXY_PORT${NC}"
echo ""

# ---- 1. 启动代理 ----
echo -e "${YELLOW}[1/5]${NC} 启用系统代理..."
networksetup -setwebproxy "$ACTIVE_SERVICE" 127.0.0.1 "$PROXY_PORT"
networksetup -setsecurewebproxy "$ACTIVE_SERVICE" 127.0.0.1 "$PROXY_PORT"
echo -e "${GREEN}  ✓${NC} HTTP/HTTPS 代理 → 127.0.0.1:$PROXY_PORT"

# ---- 2. 启动抓包 ----
echo -e "${YELLOW}[2/5]${NC} 启动 mitmdump 抓包..."
rm -f "$FLOW_FILE"
mitmdump --listen-port "$PROXY_PORT" -w "$FLOW_FILE" > /dev/null 2>&1 &
MITMDUMP_PID=$!
sleep 2

if ! curl -s -o /dev/null -w "%{http_code}" --proxy "http://127.0.0.1:$PROXY_PORT" https://www.baidu.com | grep -q 200; then
    echo -e "${RED}[错误]${NC} 代理验证失败"
    echo "请确认 mitmproxy CA 证书已安装到系统钥匙串并设为「始终信任」"
    exit 1
fi
echo -e "${GREEN}  ✓${NC} 代理工作正常，开始监听..."

# ---- 等待用户 ----
echo ""
echo -e "${CYAN}============================================"
echo "  $HINT"
echo "  （点一下播放即可，无需看完）"
echo -e "============================================${NC}"
echo ""
read -r -p "全部播放完毕后按回车继续..."

# ---- 3. 停止抓包 & 提取 URL ----
echo ""
echo -e "${YELLOW}[3/5]${NC} 停止抓包，解析视频链接..."
kill "$MITMDUMP_PID" 2>/dev/null || true
MITMDUMP_PID=""
sleep 1

FLOW_SIZE=$(du -h "$FLOW_FILE" | cut -f1)
echo -e "${GREEN}  ✓${NC} 流量文件: $FLOW_FILE ($FLOW_SIZE)"

# 多种模式匹配（覆盖不同 CDN / 小程序格式）
rm -f /tmp/video_urls_raw.txt /tmp/video_urls.txt

# 模式1: JSON 字段中的视频链接
strings "$FLOW_FILE" \
    | grep -oE '"(videoPath|videoUrl|video_url|src|playUrl|url|mp4_url|hls_url)"\s*:\s*"https?://[^"]+\.(mp4|m3u8)[^"]*"' \
    | sed 's/^"[^"]*"\s*:\s*"//;s/"$//' \
    > /tmp/video_urls_raw.txt || true

# 模式2: 直链 .mp4 / .m3u8 / .ts / .mov / .webm
strings "$FLOW_FILE" \
    | grep -oE 'https?://[a-zA-Z0-9.-]+/([^"[:space:]]+/)*[^"[:space:]]+\.(mp4|m3u8|ts|mov|webm)(\?[^"[:space:]]*)?' \
    >> /tmp/video_urls_raw.txt || true

# 模式3: 腾讯云 VOD / COS
strings "$FLOW_FILE" \
    | grep -oE 'https?://(vod|cos|cdn)[a-zA-Z0-9.-]*\.(myqcloud|qcloud|tencent|alicdn|aliyuncs)\.com/[^"[:space:]]+' \
    | grep -v '\.jpg\|\.png\|\.gif\|\.js\|\.css\|\.html' \
    >> /tmp/video_urls_raw.txt || true

# 模式4: 常见视频 CDN
strings "$FLOW_FILE" \
    | grep -oE 'https?://[a-zA-Z0-9.-]*/(video|media|stream|vod|hls|dash)/[^"[:space:]]+' \
    | grep -v '\.jpg\|\.png\|\.gif\|\.js\|\.css\|\.html' \
    >> /tmp/video_urls_raw.txt || true

sort -u /tmp/video_urls_raw.txt 2>/dev/null | grep -v '^$' > /tmp/video_urls.txt || true
TOTAL=$(wc -l < /tmp/video_urls.txt | tr -d ' ')

if [ "$TOTAL" -eq 0 ]; then
    echo -e "${RED}[错误]${NC} 未找到视频链接！"
    echo ""
    echo "可能原因："
    echo "  1. 证书未正确安装 → 运行: sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain $CERT_FILE"
    echo "  2. 视频未实际播放（仅浏览列表不算）"
    echo "  3. 使用了非标准 CDN → 手动检查: strings $FLOW_FILE | grep -iE 'mp4|m3u8|video'"
    echo ""
    echo "流量文件保留在: $FLOW_FILE 可供手动分析"
    exit 1
fi

echo -e "${GREEN}  ✓${NC} 找到 ${CYAN}$TOTAL${NC} 个视频"
echo ""
echo "视频列表:"
while IFS= read -r url; do
    echo "  $(basename "$url")"
done < /tmp/video_urls.txt
echo ""

# ---- 4. 下载 ----
echo -e "${YELLOW}[4/5]${NC} 批量下载..."
mkdir -p "$OUTDIR"

# 从抓包中自动提取 Referer（优先于默认值）
AUTO_REFERER=$(strings "$FLOW_FILE" | grep -oE 'https://servicewechat\.com/[^"]*page-frame[^"]*' | head -1 || echo "")
REFERER="${AUTO_REFERER:-$DEFAULT_REFERER}"

SUCCESS=0
FAILED=0

while IFS= read -r url; do
    fname=$(basename "$url")
    echo -n "  [$fname] "

    # 构建 curl 参数
    curl_args=(-o "$OUTDIR/$fname" -L -s -w "%{size_download}")
    [ -n "$REFERER" ] && curl_args+=(-H "Referer: $REFERER")
    curl_args+=(-H "User-Agent: $DEFAULT_UA")
    curl_args+=("$url")

    result=$(curl "${curl_args[@]}" 2>/dev/null) || result="0"

    if [ "$result" -gt 0 ] 2>/dev/null; then
        echo -e "${GREEN}${result} bytes${NC}"
        SUCCESS=$((SUCCESS + 1))
    else
        # 失败时用不带 Referer 的方式重试一次
        echo -n "重试... "
        result=$(curl -o "$OUTDIR/$fname" \
            -H "User-Agent: $DEFAULT_UA" \
            -L -s -w "%{size_download}" "$url" 2>/dev/null) || result="0"
        if [ "$result" -gt 0 ] 2>/dev/null; then
            echo -e "${GREEN}${result} bytes${NC}"
            SUCCESS=$((SUCCESS + 1))
        else
            echo -e "${RED}失败${NC}"
            FAILED=$((FAILED + 1))
        fi
    fi
done < /tmp/video_urls.txt

# ---- 5. 清理 ----
echo ""
echo -e "${YELLOW}[5/5]${NC} 清理..."
cleanup
trap - EXIT INT TERM

# ---- 结果 ----
echo ""
echo -e "${CYAN}============================================"
echo "  完成"
echo -e "============================================${NC}"
echo -e "下载成功: ${GREEN}$SUCCESS${NC}"
[ "$FAILED" -gt 0 ] && echo -e "下载失败: ${RED}$FAILED${NC}"
echo -e "输出目录: ${GREEN}$OUTDIR${NC}"
echo -e "总大小:   $(du -sh "$OUTDIR" 2>/dev/null | cut -f1)"
echo ""

if [ "$FAILED" -gt 0 ]; then
    echo -e "${YELLOW}提示: 失败的文件可重新播放后再次运行${NC}"
fi
