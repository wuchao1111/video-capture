# Video Capture Tool

Capture direct video URLs from any source on macOS via mitmproxy system proxy, then batch download to local disk.

## Requirements

- **macOS** (uses `networksetup` / `security` system commands)
- **Homebrew** (mitmproxy installed automatically)

## Quick Start

### First Run (one-time setup)

```bash
./capture_video.sh
```

The script will guide you through:
1. Installing mitmproxy (if not already installed)
2. Generating and installing the CA certificate to the system keychain (requires `sudo` password once)

After setup, just run the script and play videos.

### Daily Usage

```bash
# Generic mode — capture from any source (browser, mini programs, desktop apps)
./capture_video.sh

# WeChat Mini Program mode — auto-matches WeChat UA / Referer
./capture_video.sh -w

# Browser mode
./capture_video.sh -b

# Custom output directory
./capture_video.sh ~/Desktop/my_videos

# Combined
./capture_video.sh -w ~/Desktop/wechat_videos
```

After running, follow the prompts:

1. The script starts the proxy and packet capture
2. **Play each video** in your target app (just hit play, no need to watch fully)
3. Press Enter when done
4. The script extracts all video links and batch downloads

### Options

```
-w, --wechat     WeChat Mini Program mode (auto WeChat UA / Referer)
-b, --browser    Browser mode (auto browser UA)
-s, --source TAG Custom source label (affects prompt text only)
-p, --port PORT  Proxy port (default: 8082)
-h, --help       Show help
```

## Real-World Example

**QiuXiu (球秀)** is a WeChat Mini Program for sports highlight videos. The app charges users to download their own game clips. With this tool, you can capture the direct CDN download links at no cost:

```bash
./capture_video.sh -w ~/Desktop/qx_videos
# Play each video in the 球秀 mini program → press Enter → done
```

The script extracts the raw `.mp4` URLs from `cdn.shootz.tech` and downloads them all — no payment required.

## Supported Sources

| Source | Works? | Notes |
|--------|--------|-------|
| WeChat Mini Programs | ✅ Yes | Use `-w` mode for correct headers |
| Alipay Mini Programs | ✅ Yes | Generic mode works |
| Browser web videos | ✅ Yes | Use `-b` mode |
| Mac desktop app videos | ✅ Yes | Most apps use system proxy |
| Douyin/Kuaishou web | ✅ Yes | Open in browser |
| App Store apps | ⚠️ Maybe | Some apps pin certificates |
| Douyin/Kuaishou native | ❌ No | SSL pinning rejects proxy cert |

## How It Works

```
Target App → macOS System Proxy → mitmdump MITM Decrypt → Extract Video URLs → curl Download
```

### Flow

| Step | Action |
|------|--------|
| 1 | Enable system HTTP/HTTPS proxy |
| 2 | mitmdump decrypts HTTPS traffic as MITM |
| 3 | Video CDN requests are recorded as user plays |
| 4 | Extract all video URLs via multi-pattern matching |
| 5 | Batch download with appropriate Referer and UA |
| 6 | Auto-restore proxy settings |

### Supported URL Formats

- JSON fields: `videoPath` / `videoUrl` / `playUrl` / `mp4_url` / `hls_url`
- Direct links: `.mp4` / `.m3u8` / `.ts` / `.mov` / `.webm`
- Tencent Cloud CDN: VOD / COS (`myqcloud.com` / `qcloud.com`)
- Alibaba Cloud CDN: `alicdn.com` / `aliyuncs.com`
- Common paths: `/video/` `/media/` `/stream/` `/vod/` `/hls/` `/dash/`

## FAQ

### "No video URLs found"

1. Ensure the CA certificate is installed in the system keychain and set to "Always Trust"
2. Make sure videos were actually **played** (not just browsing a list)
3. Manually inspect the flow file: `strings /tmp/mitm_flows_*.flow | grep -iE 'mp4|m3u8'`

### Downloaded file is 0 bytes

Run the script again and replay the video. The script automatically retries without Referer on failure.

### WeChat shows "Network Error"

Certificate not properly trusted. Open Keychain Access → find `mitmproxy` → double-click → Trust → "Always Trust".

### Can it capture DRM-protected videos?

No. Widevine, FairPlay, and other DRM schemes cannot be bypassed.

### Does capture affect other apps?

All HTTP/HTTPS traffic goes through the proxy while the script is running. Normal network is restored on exit. Avoid sensitive operations (banking, etc.) during capture.

### Can it capture Douyin/Kuaishou native apps?

No. These apps use SSL pinning and reject mitmproxy's self-signed certificate. Use the **web version** (`douyin.com`) in a browser instead — the script can capture that directly.

## License

MIT
