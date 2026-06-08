# 视频抓取工具

通过 mitmproxy 系统代理抓取任意来源播放的视频直链，批量下载到本地。

## 系统要求

- **macOS**（依赖 `networksetup` / `security` 系统命令）
- **Homebrew**（脚本会自动安装 mitmproxy）

## 快速开始

### 首次使用（一次性设置）

```bash
./capture_video.sh
```

脚本会自动引导你完成：
1. 安装 mitmproxy（如未安装）
2. 生成并安装 CA 证书到系统钥匙串（需输入一次 `sudo` 密码）

之后每次使用只需运行脚本 + 播放视频即可。

### 日常使用

```bash
# 通用模式 — 抓任意来源（浏览器、小程序、桌面应用）
./capture_video.sh

# 微信小程序模式 — 自动匹配微信 UA / Referer
./capture_video.sh -w

# 浏览器模式
./capture_video.sh -b

# 指定输出目录
./capture_video.sh ~/Desktop/我的视频

# 组合使用
./capture_video.sh -w ~/Desktop/微信视频
```

运行后按提示操作：

1. 脚本自动启动代理和抓包
2. 在目标应用中**逐个播放**视频（点一下播放即可，无需看完）
3. 全部播完后按回车
4. 脚本自动提取链接并批量下载到指定目录

### 命令行选项

```
-w, --wechat     微信小程序模式（自动匹配微信 UA / Referer）
-b, --browser    浏览器模式（自动匹配浏览器 UA）
-s, --source TAG 自定义来源标签（仅影响提示文字）
-p, --port PORT  代理端口（默认 8082）
-h, --help       显示帮助
```

## 适用场景举例

**球秀小程序**是一款运动高光视频平台，用户查看自己的比赛精彩片段需要付费下载。通过本脚本，可以直接抓取 CDN 直链免费下载：

```bash
./capture_video.sh -w ~/Desktop/球秀视频
# 在球秀小程序中逐个播放视频 → 按回车 → 搞定
```

脚本自动从 `cdn.shootz.tech` 提取原始 `.mp4` 链接并批量下载，无需付费。

## 支持抓取的来源

| 来源 | 能否抓取 | 说明 |
|------|----------|------|
| 微信小程序 | ✅ 可以 | 用 `-w` 模式自动匹配请求头 |
| 支付宝小程序 | ✅ 可以 | 通用模式即可 |
| 浏览器网页视频 | ✅ 可以 | 用 `-b` 模式 |
| Mac 桌面应用内视频 | ✅ 可以 | 大部分应用走系统代理 |
| 抖音/快手网页版 | ✅ 可以 | 浏览器打开 dy.com / kuaishou.com |
| App Store 应用 | ⚠️ 看情况 | 部分应用锁定证书，不走系统代理 |
| 抖音/快手客户端 | ❌ 不行 | App 自带 SSL Pinning，拒绝代理证书 |

## 工作原理

```
目标应用 → macOS 系统代理 → mitmdump 中间人解密 → 提取视频直链 → curl 下载
```

### 执行流程

| 步骤 | 操作 |
|------|------|
| 1 | 启用系统 HTTP/HTTPS 代理，指向 mitmdump |
| 2 | mitmdump 以中间人模式解密 HTTPS 流量并保存 |
| 3 | 用户播放视频，CDN 请求被记录到流量文件 |
| 4 | 从流量文件中多模式匹配提取所有视频链接 |
| 5 | 批量下载，自动附带合适的 Referer 和 UA |
| 6 | 自动关闭代理，恢复网络 |

### 支持的 URL 格式

- JSON 字段：`videoPath` / `videoUrl` / `playUrl` / `mp4_url` / `hls_url`
- 直链：`.mp4` / `.m3u8` / `.ts` / `.mov` / `.webm`
- 腾讯云 CDN：VOD / COS（`myqcloud.com` / `qcloud.com`）
- 阿里云 CDN：`alicdn.com` / `aliyuncs.com`
- 常见路径：`/video/` `/media/` `/stream/` `/vod/` `/hls/` `/dash/`

## 常见问题

### 提示「未找到视频链接」

1. 确认 CA 证书已安装到系统钥匙串并设为「始终信任」
2. 确认视频确实**播放了**（不是仅浏览列表页，要点开播放）
3. 手动分析保留的流量文件：`strings /tmp/mitm_flows_*.flow | grep -iE 'mp4|m3u8'`

### 下载的视频是 0 字节

重新运行脚本再次播放即可。脚本下载失败时会自动不带 Referer 重试一次。

### 微信提示网络异常

证书未正确安装。打开「钥匙串访问」→ 找到 `mitmproxy` → 双击 →「信任」→ 设为「始终信任」。

### 能抓加密视频吗（DRM）？

不能。Widevine、FairPlay 等 DRM 加密的视频无法直接下载，这是版权保护机制。

### 抓包会影响其他应用的网络吗？

运行期间所有 HTTP/HTTPS 流量都经过代理，关闭脚本后自动恢复。抓包期间建议不要进行网银等敏感操作。

### 抖音客户端能抓吗？

不能。抖音、快手等主流短视频 App 自带 SSL Pinning（证书绑定），会拒绝 mitmproxy 的自签证书。解决方案是用**网页版**（`douyin.com`），浏览器播放后脚本直接就能抓。

## License

MIT
