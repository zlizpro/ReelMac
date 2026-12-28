# 更新日志

## 未发布

- 播放中切换栏目：内嵌播放器正在加载/播放/暂停/缓冲时点击侧边栏栏目，不再暂停关闭，自动转入独立播放器继续播放；独立窗口以较小尺寸悬浮在右上角并置顶，焦点留在主窗口方便继续浏览/搜索；主窗口显示目标栏目。手动「返回」仍暂停关闭，手机遥控 Home/Back 行为保持不变。

## 0.3.2 (build 5) — 2026-12-28

下载目录与品牌清理版：保存目录可用系统选择器自选，默认迁移到 ~/Downloads/幕客；界面与其他品牌名称清理。


- 下载保存目录：设置 → 下载新增「选择…」按钮，使用系统文件夹选择器（NSOpenPanel）挑选保存目录并立即持久化；默认目录改为 `~/Downloads/幕客`，启动时自动把旧的 `Lvguo/lvguo/muke/GuoDuo` 默认路径迁移到幕客目录；保存空路径回落到默认目录
- 品牌清理：设置/更新提示里的 `lvguo-core` 统一改为「幕客内核」；手机遥控页图标路径改为 `/reelmac-icon.png`（服务端保留旧 `/guoduo-icon.png` 别名）、诊断文件改为 `reelmac-diagnostics-*.json`、Cookie 改为 `reelmac_remote`（兼容旧 `lvguo_remote`）、localStorage 改 `reelmac.*` 并兼容旧键；README 注明内核上游归属；源码残留注释清理
- 未改动：`liblvguo_core.dylib`/`GuoDuoKit`/`GuoDuoCore` 等内部模块名与 GPL 归属说明、旧数据迁移路径 `GuoDuoMac`、遥控协议兼容标识 `_guoduo._tcp`/`guoduo-tv`、内容源名称 红果/西饭/河马

## 0.3.1 (build 4) — 2026-12-28

布局修复版：统一网格海报卡片画幅与文字行高，修复搜索/榜单/分类等页面卡片参差不齐。


- 修复：搜索/榜单/分类等网格中的 PosterCard 参差不齐——统一固定 3:4 画幅（Color.clear.aspectRatio + overlay + clipShape），标题与副标题固定行高；修复不同来源封面比例/缺副标题导致卡片高度不一致

## 0.3.0 (build 3) — 2026-12-28

账号管理与多账号版本：侧边栏显示真实头像/昵称，新增「账号与切换」弹窗；支持多账号切换、添加新号、移除已保存账号、登录失效重登、账号卡片 UID/VIP/剩余天数/上次使用；离线队列与播放进度按账号隔离。


- 账号与切换：侧边栏显示当前红果账号头像/昵称，点击打开「账号与切换」弹窗；支持多账号列表与切换、当前徽标、添加新号登录（`addAccount`）、退出当前账号确认；接入 core `accounts.list / accounts.switch / accounts.remove`，`me.profile` 解析昵称/头像；切换/退出时清理本地账号库避免串号；`/api/profile` 返回真实昵称/头像
- 多账号数据隔离：离线队列 `PendingSyncOp` 增加 `accountId`，收藏/历史/进度按账号存储与回放；切换前先 flush 当前账号队列，未清空则中止并提示「当前有 N 条未同步变更」；播放上报带 `accountId`，切号时暂停播放并回首页；退出当前账号前同样尝试 flush 并清空该账号队列
- 账号卡片信息：显示 UID、剩余天数、VIP 徽标、上次使用时间；弹窗底部显示「待同步 N 条」；非当前账号支持 ⋯ 菜单「切换到此账号 / 移除已保存账号」（移除前确认）；切换失败提示登录失效时显示「重新登录」；退出账号确认提示未同步变更；添加新号登录后自动回到「账号与切换」弹窗

## 0.2.0 (build 2) — 2026-12-28

Universal 通用二进制版本：新增 SQLite WAL 主存储与离线同步队列、签名片源策略、系统画中画 / 媒体键 / 截图、播放诊断一键自动修复、在线多集合一连续时间轴、手机遥控弹窗/搜索/预约、English / 繁體中文界面与手机遥控页本地化。


- 修复：幕客状态文件与 lvguo-core 加密 `library.json` 同名互相覆盖，迁移为独立 `app-state.json`（自动迁移旧备份；`.bak` 自愈）
- 播放器：画面适应/铺满裁切/虚化氛围、0°/90°/180°/270° 旋转、倍速 0.25×–2.0× + 滑块、长按空格 350ms 纯净 2×、S/D 与 [ / ] 调速、A 自动连播、防休眠、45 秒卡顿看门狗、备用线路轮换、按剧跳过片头/片尾
- 设置：播放快捷键速查；下载全局限速、启动自动恢复、完成通知、分集多选下载
- 搜索：支持粘贴红果分享链接/ID 直接定位剧集
- 本地化：中文系统安装名为 `幕客.app`，其他语言为 `ReelMac.app`（`InfoPlist.strings` + `scripts/install_local.sh`）
- 官方 Core 渠道恢复为 1.5.2 基线（测试构建不再作为官方更新）
- 片源策略：西饭/河马端点、路径、版本参数、请求头迁移到 Ed25519 签名的 `source-policy.json`；内置签名策略 + 本地/远程更新 + `.bak` 回滚；设置页「片源策略」卡片；签名工具 `scripts/sign_source_policy.py`
- macOS 集成：AVPlayerLayer 系统画中画（顶部「画中画」/ `I`）、Now Playing 控制中心信息与媒体键命令（播放/暂停/上一集/下一集/快进快退/拖动）、当前画面 PNG 截图到 `~/Downloads/幕客截图/`
- 诊断：新增「一键自动修复」（刷新取流 → 换清晰度 → 备用线路，逐步验证并展示修复记录）
- 手机遥控：`/api/remote/state` 暴露电视弹窗 `dialog`（使用须知/更新提示/休息屏），新增 `/api/remote/dialog` 操作；companion 轮询并弹出手机端对话框；`/api/remote/input` 同步搜索框并自动切到搜索页、提交触发搜索
- 离线同步：新增 `pending-sync.json` 待同步队列（收藏/历史删除），未登录或云端失败入队；启动/登录/每 60 秒回放并清除，待同步期间覆盖云端列表不丢失本地意图
- 在线多集合一：播放器设置/菜单可开启本季连续时间轴，合并进度条跨集拖动、标题显示合集集数、按集加载弹幕与本地进度；基于 AVQueuePlayer 无缝预加载
- 手机遥控预约：新增 `/api/reservation` 添加/取消预约，登录态预约列表同步
- 本地存储：接入 SQLite WAL（`reelmac.sqlite3`，`kv` 表保存 `app_state`/`pending_sync`）；启动优先读 SQLite，JSON 镜像/备份缺失或损坏时自动修复；JSON 双文件都损坏时仍可从 SQLite 恢复
- 离线进度队列：`progress.report` 返回 `localOnly` 时入队，联网/登录后补报；播放成功上报自动移除该剧待同步进度
- Universal 二进制：App 可执行文件、`liblvguo_core.dylib`、Sparkle 均同时包含 arm64 + x86_64；`package_app.sh` 默认走 `build.sh --universal`，`build_core.sh` 构建双架构核心库
- 本地化：新增 `L10n.t` 与 `Resources/en.lproj` / `Resources/zh-Hant.lproj` 的 `Localizable.strings`（372 条主界面字符串），设置/播放器/玻璃菜单/侧边栏/首页等随系统语言切换；`Info.plist` 增加 `zh-Hant`；修复 `build.sh` 无参数时 bash 3.2 空数组展开错误
- 本地化补全：`L10n.format` 动态格式串（Episode N / 合集 N 集 / 已看第 N 集 等）与 SwiftUI `%lld` 自动格式键；toast 提示静态文案本地化；手机遥控页内置运行时 DOM 翻译（English / 繁體，244 条短语 + 16 条动态规则）；移除线上 1.5.3 test core 产物

## 0.1.0 (build 1) — 2026-12-27

首个公开版本。

- SwiftUI 桌面短剧客户端：首页、榜单、分类、搜索、收藏、历史、预约、下载
- 三源内容：红果 / 西饭 / 河马
- AVPlayer 播放器：清晰度、倍速、选集、自动连播、弹幕、环境光、独立播放窗口
- 手机遥控网页（扫码）与果多 TV 遥控协议兼容
- 观看时长提醒与休息锁屏
- Sparkle 2 自动更新 + lvguo-core 签名热更新
- 全中文菜单栏、浅色/深色主题
