# 幕客（ReelMac）

**原生 SwiftUI 的 macOS 短视频 · 短剧集中平台**：把红果、西饭、河马等多个平台的短剧/短视频内容集中到一个桌面 App，统一浏览、搜索、播放、收藏、下载与局域网手机遥控，不用在多个 App 之间来回切换。

> 基于 SwiftUI + Rust 内核（上游开源库 `lvguo-core`），播放使用 AVPlayer，支持 Sparkle 2 自动更新与内核热更新。

![幕客首页](pages/assets/screenshot-home.png)

![幕客播放页](pages/assets/screenshot-player.png)

## 功能

- **短视频集中平台**：聚合红果、西饭、河马三源内容，首页推荐、榜单、分类与搜索统一呈现；一次搜索跨平台找剧，详情/选集/播放体验一致，不必在多个短视频 App 之间切换
- **桌面短剧资料库**：首页推荐与轮播、8 个榜单、分类筛选、搜索、收藏、历史、预约、下载
- **下载目录可选**：设置 → 下载 → 保存目录点「选择…」用系统文件夹选择器挑选目录；默认 `~/Downloads/幕客`，旧版 `Lvguo/muke` 路径自动迁移
- **账号与切换**：侧边栏显示当前红果账号头像/昵称，弹窗支持多账号列表/切换、添加新号、移除已保存账号、退出当前账号确认与登录失效重登；离线队列与进度按账号隔离
- **三源内容**：红果 / 西饭 / 河马，搜索与详情统一呈现（短视频/短剧集中入口）
- **播放中转栏目**：播放时点击侧边栏栏目不会打断视频，自动转为右上角悬浮独立播放器继续播放，主窗口保持可浏览
- **原生播放器**：AVPlayer 播放、清晰度、倍速（0.25×–2.0×）、选集、自动连播、弹幕、环境光与独立播放窗口；画面适应/铺满/虚化氛围、90° 步进旋转、按剧记住片头/片尾跳过、在线多集合一（连续时间轴跨集拖动）、长按空格 2×、卡顿看门狗与备用线路切换、系统画中画（PiP）、Now Playing / 媒体键、当前画面 PNG 截图、诊断面板一键自动修复
- **手机遥控**：同一 Wi‑Fi 下扫码打开网页遥控，支持搜索、选剧、选集、进度、收藏、设置；兼容果多 TV 遥控协议；支持手机同步电视搜索框、操作电视弹窗（使用须知/更新提示/休息屏）与预约上线
- **桌面体验**：左侧边栏导航、浅色/深色主题、全中文精简菜单栏、停靠栏菜单、原生窗口；支持粘贴分享链接/ID 直接定位剧集
- **观看关怀**：观看时长提醒、休息锁屏
- **自动更新**：Sparkle 2 应用更新；幕客内核独立热更新（Ed25519 签名 + 回退）；西饭/河马结构化片源策略包（Ed25519 签名、6 小时检查、可回滚、不执行远程脚本）
- **本地优先**：观看进度、收藏、历史、下载都保存在本机，数据目录 `~/Library/Application Support/ReelMac/`（SQLite WAL 主存储 `reelmac.sqlite3`，JSON 镜像/备份 `app-state.json`、`pending-sync.json`）；离线/未登录的收藏、历史删除与观看进度进入待同步队列，联网并登录后自动回放

## 下载与安装

从 [Releases](https://github.com/zlizpro/ReelMac/releases/latest) 下载 `ReelMac-<版本>.dmg`：

1. 打开 DMG，把 **ReelMac.app** 拖进「应用程序」；中文系统安装脚本会命名为 **幕客.app**，其他语言为 **ReelMac.app**（`./scripts/install_local.sh`）
2. 首次打开如果提示“无法验证开发者”，在「应用程序」里 **右键 → 打开**；或执行：
   ```bash
   xattr -dr com.apple.quarantine "/Applications/ReelMac.app"
   ```
3. 之后的新版本由 Sparkle 自动检查和更新

要求：macOS 13 及以上，Apple Silicon（arm64）或 Intel（x86_64）；发布包为 Universal 通用二进制。

> 当前版本为自签名（`ReelMac Signing`），未经 Apple 公证；首次安装需要右键打开，后续 Sparkle 更新不会再次弹 Gatekeeper。

## 使用

- **手机遥控**：菜单栏 **幕客 → 设置… → 手机遥控** 开启「允许手机遥控」并点「显示二维码」；手机和 Mac 连同一个 Wi‑Fi，用系统相机扫码即可。也可以从播放器 **菜单 → 更多 → 手机遥控** 打开二维码。
- **遥控地址**：`设置 → 手机遥控` 里显示本机地址，形如 `http://<Mac 局域网 IP>:8765/#remote`。如果手机打不开，检查是否同一 Wi‑Fi、手机是否开了 VPN/代理、路由器是否开启 AP 隔离。
- **独立播放窗口**：播放页点「独立窗口」可把视频放进单独窗口；点「收回」回到主窗口播放，关闭主窗口不会中断独立播放。
- **画中画 / 媒体键 / 截图**：播放页点「画中画」或按 `I` 进入系统 PiP；支持锁屏/控制中心 Now Playing 与键盘媒体键；点「截图」保存 PNG 到 `~/Downloads/幕客截图/`。
- **片源策略**：设置页「片源策略」卡片可查看签名版本、配置远程 `source-policy.json` 地址、每 6 小时自动检查并支持回滚；生成/签名用 `scripts/sign_source_policy.py`。
- **数据目录**：`~/Library/Application Support/ReelMac/`（幕客状态 `app-state.json` 与备份 `.bak`、`page_cache/`、`remote-state.json`；`library.json` 为核心加密数据，勿混用）
- **更新**：菜单栏 **幕客 → 检查更新…**，或设置页「更新」卡片

## 从源码构建

要求：macOS 13+、Xcode Command Line Tools（Swift 5.9+）。`scripts/build.sh` 优先使用 `MacOSX26.5.sdk` 以兼容 `@State` 属性包装器，缺少该 SDK 时回退默认 SDK（可用 `SDKROOT` 覆盖）。

```bash
# 1. 拉取并构建 lvguo-core（生成 Vendor/liblvguo_core.a + dylib）
./scripts/build_core.sh

# 2. 下载 Sparkle 2 到 Vendor/SparkleDist
./scripts/fetch_sparkle.sh

# 3. 构建并打包
./scripts/package_app.sh          # -> dist/ReelMac.app

./scripts/install_local.sh        # 按系统语言安装到 /Applications（中文=幕客.app）

# 4. 发行版（签名 + DMG + appcast）
./scripts/release.sh              # 自动优先 Developer ID，其次 ReelMac Signing
```

其他脚本：

- `./scripts/test.sh`：运行单元测试（CoreLoader 版本比较、SSRF 守卫、片源解析、待同步队列、设置兼容、本地库、签名策略校验）
- `./scripts/smoke_test.sh`：冷/热启动、首页快照、搜索、缓存与启动埋点冒烟
- `./scripts/sign_and_notarize.sh`：嵌入 Sparkle、签名、生成 DMG；有 Developer ID 时自动公证
- `./scripts/generate_appcast.sh`：用 Sparkle `generate_appcast` 生成签名 `appcast.xml`
- `env -u PYTHONPATH swift run GuoDuoProbe`：core 网络/功能探针

## 更新日志

见 [CHANGELOG.md](CHANGELOG.md) 与 [Releases](https://github.com/zlizpro/ReelMac/releases)；项目主页：[zlizpro.github.io/ReelMac](https://zlizpro.github.io/ReelMac/)。

## 许可与致谢

本项目以 [GPL-3.0-only](LICENSE) 授权。完整的第三方署名见 [NOTICE](NOTICE)：

- [GuoDuo-TV](https://github.com/81199000/GuoDuo-TV)（GPL-3.0-only）：手机遥控网页与协议设计的上游参考
- [lvguo-core](https://github.com/Amor5207/lvguo-core)（GPL-3.0-only）：Rust 内容核心
- [Sparkle 2](https://github.com/sparkle-project/Sparkle)（MIT）：自动更新框架

本项目为独立命名的 macOS 客户端，与「果多 / GuoDuo」官方无隶属、授权或背书关系。

## 构建（Universal）

`./scripts/package_app.sh` 默认用 `scripts/build.sh --universal` 构建 arm64 + x86_64 通用包，核心库 `scripts/build_core.sh` 也会经 lipo 合成 arm64 + x86_64（需要先 `rustup target add x86_64-apple-darwin`）。日常开发可用 `./scripts/build.sh` 只构建本机 arm64（更快）。

- 界面本地化：系统语言为英文显示 English，繁体中文显示 繁體中文（`Resources/en.lproj`、`Resources/zh-Hant.lproj` 的 `Localizable.strings`，372 条主界面字符串；动态插值文案已支持常用格式（第 N 集 / 共 N 集 / 合集 N 集等），手机遥控网页按浏览器语言自动切换 English / 繁體中文）。
