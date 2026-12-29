# 幕客 ReelMac 优化计划（2026-12-29）

> **面向 AI 代理的工作者：** 必需子技能：使用 superpowers:subagent-driven-development（推荐）或 superpowers:executing-plans 逐任务实现此计划。步骤使用复选框（`- [ ]`）语法来跟踪进度。

**目标：** 提升第三方片源（西饭/河马）的稳定性与播放体验，把内核热更新升级为「上游发现 → 审阅签名 → 客户端定时检查」的半自动流程，随后处理 AppState 拆分与设置页小项。

**架构：** 先修 `OtherSources.swift` 的正确性与网络层；再增加通用本地流代理承接第三方请求头/Range/重试；内核侧新增上游检查与一条式发布脚本；最后拆分 AppState 与 P2 体验项。所有发布动作仍需人工确认，签私钥不进入 CI。

**技术栈：** Swift 6.2 / SwiftUI / URLSession / XCTest / Rust lvguo-core / Python 签名脚本 / GitHub Actions / Sparkle。

**已完成（不在本计划范围）：** 0.3.7 应用名称本地化修复、`ReelMacTests` 16 个测试、`scripts/test.sh`、`scripts/build.sh` SDK 回退与 CommandLineTools Swift 优先。

---

## 优先级总览

| 阶段 | 内容 | 收益 | 风险/成本 |
| --- | --- | --- | --- |
| P0-1 | 第三方片源正确性修复 | 减少起播失败、串页、错集、锁定集丢失 | 低 |
| P0-2 | 第三方网络层与缓存/熔断 | 降低延迟与重复请求，错误可读 | 中 |
| P0-3 | 内核上游检查 + 发布脚本 + 客户端定时检查 + x86_64 清单 | 上游更新可及时跟进，减少手工漏发 | 低-中 |
| P1-1 | 第三方本地流式代理（UA/Referer/Range/重定向/换线路） | 对齐 GuoDuo iOS 的播放稳定性 | 中-高 |
| P1-2 | 第三方清晰度/多 Gear 与跨源恢复 | 清晰度与自动降级真正生效 | 中 |
| P2-1 | 片源策略扩展（默认 URL、过期检查、媒体头） | 上游变更无需发版 | 低 |
| P2-2 | AppState 拆分与设置页小项 | 可维护性、体验补全 | 中 |

**明确不做：** 自定义片源订阅 / TVBox / 爬虫源；CI 持有 Ed25519 签名私钥；取消人工审阅后自动发布内核；自动升级 Sparkle 版本号或推送发布。

---

## 阶段 1（P0-1）：第三方片源正确性修复

**涉及文件：**
- 修改：`Sources/GuoDuoKit/OtherSources.swift`
- 修改：`Sources/GuoDuoKit/Models.swift`（`DetailEpisode` 增加 `locked: Bool?`）
- 修改：`Sources/ReelMac/Pages.swift`（详情集数显示锁定标记）
- 修改：`Sources/ReelMac/Remote/RemoteContentAPI.swift` 及 companion 生成的 detail 数据（确认新增可选字段不破坏旧客户端）
- 测试：`Tests/ReelMacTests/ReelMacTests.swift`（新增纯函数测试）

### 任务 1.1：播放地址解析改为 best-effort

- [ ] **步骤 1：抽出测试用纯函数与注入点**

在 `OtherSources.swift` 增加内部可测函数，保留现有 SSRF 校验：

```swift
struct OtherMediaResolution: Equatable {
    let url: String
    let warning: String?
}
// 行为：HEAD 失败（超时/断网/非重定向错误）返回原始 URL + warning；
// 只有 3xx 才继续跳转；最多 5 跳；每一跳和最终 URL 都调用 SSRFGuard；
// 第 5 跳仍重定向时返回原始 URL 或抛 OtherSourceError.unavailable，不能返回未校验 URL。
func resolveOtherMediaURL(_ raw: String, head: (URL) async throws -> (URL?, Int)) async throws -> OtherMediaResolution
```

- [ ] **步骤 2：写失败测试**

在 `ReelMacTests.swift` 添加：
- `testOtherMediaResolveFallsBackToOriginalOnHeadError`：`head` 抛错时返回原始 URL。
- `testOtherMediaResolveRejectsSixthRedirect`：连续 5 次 302 后抛错或回退原始地址，绝不返回第六跳地址。
- `testOtherMediaResolveValidatesRedirectTarget`：302 指向 `http://127.0.0.1/x` 时抛错。

- [ ] **步骤 3：运行测试确认失败**

运行：`./scripts/test.sh --filter ReelMacTests/testOtherMediaResolve 2>&1 | tail -30`
预期：编译失败或测试失败（函数不存在/行为不符）。

- [ ] **步骤 4：实现并让 `OtherSources.play` 调用**

`OtherSources.play` 中 `xifan`/`hema` 拿到 playUrl 后调用 `resolveOtherMediaURL`；HEAD 失败不再阻断起播，只记录诊断日志（不打印 URL query）；最终 `Gear.mainUrl` 使用返回的 `url`。

- [ ] **步骤 5：运行测试与构建**

运行：`./scripts/test.sh --filter ReelMacTests` 预期：全部通过。
运行：`./scripts/build.sh` 预期：BUILD SUCCEEDED。
运行：`./scripts/smoke_test.sh --no-build` 预期：ALL PASS。
提交：`git commit -m "fix(others): make pre-play media URL resolution best-effort"`。

### 任务 1.2：河马/西饭数据校验与锁定集保留

- [ ] **步骤 1：写解析测试**

在 `ReelMacTests.swift` 添加并内嵌固定 JSON fixture（不访问网络）：
- `testHemaBrowseRejectsMismatchedPage`：响应 `page != 请求页` 时抛 `OtherSourceError.unavailable`。
- `testHemaDetailFiltersMismatchedBookIdAndDedupesChapters`：过滤 `bookId` 不符的分集、去重 `chapterId`。
- `testXifanDetailNormalizesVidFromParsedSeriesID`：传入 `xifan:src:show:ep4` 时 detail 的每个 `vid` 为 `xifan:src:show:<episodeId>`。
- `testLockedEpisodesArePreserved`：`unlock != true` / `isCharge != "0"` 的分集保留且 `locked == true`。
- `testXifanTitleConflictFiltered`：命中 `VERIFIED_TITLE_CONFLICTS` 的剧集标题被过滤。

- [ ] **步骤 2：运行测试确认失败**

运行：`./scripts/test.sh --filter ReelMacTests/testHema 2>&1 | tail -20` 预期：新测试失败。

- [ ] **步骤 3：实现解析修复**

- `hemaBrowse`：解析 `__NEXT_DATA__` 后校验 `pageProps.page == pg`、`typeThreeId == (slug 对应请求值)`；不匹配抛 `unavailable("河马列表数据与请求不一致")`。
- `hemaDetail`：逐集校验所属 `bookId` 与 `bookInfoVo` 一致、按 `chapterId` 去重；`isCharge != "0"` 或非免费标记写为 `locked = true`，不再 `filter` 掉。
- `xifanDetail`：用解析得到的 `source` / `duanjuId` 拼 `xifan:<source>:<duanjuId>:<episodeId>`；从新版 `GuoDuo/core/upstream/xifan.js` 移植 `VERIFIED_TITLE_CONFLICTS`（完整列表复制为常量，不缩写）；未解锁集保留 `locked = true`。
- `Models.swift` 的 `DetailEpisode` 增加 `public var locked: Bool?`（默认 `nil`，Codable 兼容旧 JSON）。
- `Pages.swift` 详情集数网格和 `RemoteContentAPI` detailJSON：`locked == true` 时显示锁标记；点击锁定集提示「该集需前往官方平台观看」，不进入播放。
- 同步更新 companion.html 需展示的 detail JSON 字段（若移动端不消费则不改）。

- [ ] **步骤 4：运行验证**

运行：`./scripts/test.sh` 预期：全部通过。
运行：`./scripts/build.sh` 预期：BUILD SUCCEEDED。
运行：`./scripts/smoke_test.sh --no-build` 预期：ALL PASS。
用 `GuoDuoProbe` 临时加样本验证西饭/河马 detail 各一例（验证后还原 probe，不提交）。
提交：`git commit -m "fix(others): validate hema/xifan responses and preserve locked episodes"`。

---

## 阶段 2（P0-2）：第三方网络层、缓存与熔断

**涉及文件：**
- 修改：`Sources/GuoDuoKit/OtherSources.swift`
- 新增：`Sources/GuoDuoKit/OtherSourceNetworking.swift`（共享 URLSession、in-flight 合并、TTL 缓存、主机冷却、错误映射）
- 测试：`Tests/ReelMacTests/ReelMacTests.swift`

### 任务 2.1：共享会话、超时与错误分类

- [ ] **步骤 1：写测试**

纯逻辑测试（不联网）：
- `testOtherErrorMapping`：URLError.timedOut → `OtherSourceError.timeout`；HTTP 403/429 → `unavailable("请求过于频繁/拒绝访问")`；HTTP 5xx → `unavailable("上游暂时不可用")`；JSON 解析失败 → `unavailable("数据格式变化")`。
- `testInFlightCoalescingKey`：相同 source+path+params 生成同一 cache key，不同 page 不合并。
- `testHostCooldownMatrix`：连续 2 次 403/429 后 `isCoolingDown(host, now)` 60 秒内为真，1 次失败为假。

- [ ] **步骤 2：实现 `OtherSourceNetworking.swift`**

```swift
enum OtherSourceError: LocalizedError, Equatable {
    case invalidID(String), unavailable(String), timeout, locked
}
actor OtherSourceCache {
    struct Entry { let expires: Date; let data: Data }
    private var entries: [String: Entry] = [:]
    private var inflight: [String: Task<Data, Error>] = [:]
    func value(for key: String) -> Data?
    func store(_ data: Data, for key: String, ttl: TimeInterval)
    func coalesce(key: String, operation: @escaping @Sendable () async throws -> Data) async throws -> Data
}
actor HostCooldown {
    func shouldSkip(_ host: String, now: Date = Date()) -> Bool
    func recordFailure(_ host: String, now: Date = Date())
    func recordSuccess(_ host: String)
}
```

`PublicHTTP` 改用共享 `URLSession`（禁用自动重定向，保留每跳 SSRF 校验）；API 请求：
- 首页/搜索整体 deadline 8 秒，详情/播放 10 秒；超时映射 `OtherSourceError.timeout`；
- `OtherSources` 的 JSON 请求按 key 缓存：题材 300s（已有）、详情 30s 仅用于展示、搜索 20s；**播放前仍重新拉取详情验证解锁状态，不读缓存锁状态**；
- 同一 key 并发请求走 `coalesce`；失败后按 host 冷却 60s/180s，冷却中快速失败并让调用方走缓存/其他源。

- [ ] **步骤 3：运行测试与替换调用**

运行：`./scripts/test.sh` 预期：全部通过。
将 `OtherSources` 中 `PublicHTTP.request` 调用改为共享网络层；`searchOtherSources` 保持并行（现有 `async let`）；首页各源行失败时保留缓存快照，避免整页空白。
提交：`git commit -m "perf(others): shared session, request coalescing, TTL cache and host cooldown"`。

---

## 阶段 3（P0-3）：内核更新半自动化

**涉及文件：**
- 新增：`scripts/check_upstream_core.sh`
- 新增：`scripts/release_core.sh`
- 新增：`.github/workflows/core-watch.yml`
- 修改：`scripts/sign_core_manifest.py`（无需改接口，发布脚本同时传 `--arm64 --x64`）
- 修改：`Sources/ReelMac/AppState.swift`（`startCoreUpdatePolling` 定时 check）
- 修改：`Sources/ReelMac/SettingsView.swift`（回滚后提示重启）
- 测试：`Tests/ReelMacTests/ReelMacTests.swift`（`CoreUpdateCadence.shouldCheck`）

### 任务 3.1：上游版本检查脚本

- [ ] 新增 `scripts/check_upstream_core.sh`：

```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="${LVGUO_CORE_REMOTE:-https://github.com/Amor5207/lvguo-core.git}"
PIN="$(cat "$ROOT/core/LVGUO_CORE_COMMIT")"
LATEST_TAG="$(git ls-remote --tags "$UPSTREAM" 'core-v*' | sed 's#.*refs/tags/##' | grep -v '\^{}' | sort -V | tail -1)"
PIN_TAG="$(git ls-remote --tags "$UPSTREAM" 'core-v*' | awk -v p="$PIN" '$2=="refs/tags/"t"^{}"{print t}' 2>/dev/null || true)"
# 输出：当前 pin 是否等于最新 core-v tag；有新 tag 时打印提示并 exit 2，供 CI 发 issue
```

（实现时用一次 `git ls-remote` 结果在 awk 中同时求最新 tag 和 pin 对应 tag，避免重复请求。）

- [ ] 新增 `.github/workflows/core-watch.yml`：`schedule` 每日一次 + `workflow_dispatch`，`macos-14` 上运行检查脚本；有新版本时 `gh issue create --title "上游核心有新版本 $LATEST_TAG"`（若同名 open issue 已存在则跳过），不自动构建/发布。先在本地 `bash scripts/check_upstream_core.sh` 验证输出。

### 任务 3.2：一条式内核发布脚本

- [ ] 新增 `scripts/release_core.sh`：参数为版本号（缺省从源码 `core/Cargo.toml` 读取），流程：
  1. 检查工作区干净、私钥文件存在；
  2. `LVGUO_CORE_COMMIT` 更新为 `git ls-remote <upstream> refs/tags/core-v<version>^{}` 解析出的 commit；
  3. 运行 `./scripts/build_core.sh` 产出 Universal `Vendor/liblvguo_core.dylib`；
  4. 复制到 `pages/core-v<version>/macos-aarch64/liblvguo_core.dylib` 与 `.../macos-x86_64/liblvguo_core.dylib`；
  5. 运行 `python3 scripts/sign_core_manifest.py --version <version> --base-url https://zlizpro.github.io/ReelMac --arm64 ... --x64 ... --notes "<从 CHANGELOG/core 获取>" --out pages/core-manifest.json`；
  6. 自验 `pages/core-manifest.json` 的 version/两个 target/签名长度；不自动 commit/push，打印下一步命令。

- [ ] 用 `--version 1.5.2` 对当前产物在临时目录试跑一次（不覆盖现有 manifest，或备份后恢复），确认 `file` 显示 Universal 且两个 target 都有 sig。

### 任务 3.3：客户端定时检查内核更新

- [ ] 在 `CoreUpdateModels.swift` 增加纯函数并写测试：

```swift
public enum CoreUpdateCadence {
    public static let interval: TimeInterval = 6 * 60 * 60
    public static func shouldCheck(lastCheckAt: Int64?, now: Date = Date()) -> Bool {
        guard let last = lastCheckAt, last > 0 else { return true }
        return now.timeIntervalSince1970 - Double(last) >= interval
    }
}
```

测试文件 `ReelMacTests.swift` 覆盖 `nil`、刚刚检查、超过 6 小时、未来时间戳（不应触发）四个用例。

- [ ] 修改 `AppState.startCoreUpdatePolling`：5 秒 timer 仍只读 status；新增每 60 秒节流判断：若 `CoreUpdateCadence.shouldCheck(lastCheckAt: st.lastCheckAt)` 且 `!coreUpdateBusy`、`engine.state != .playing`、无 `coreRestartPrompt`，则在 detached 调用 `c.coreUpdateCheck(autoDownload: true)` 并 `applyCoreUpdateStatus`；失败写 `lastError` 不弹 toast。监听 `NSApplication.didBecomeActiveNotification`，回到前台也按同一 cadence 判断一次。
- [ ] 手动验证：在自定义渠道指向本地签名测试 manifest（版本 1.5.3）冷启动应用，等待 2 秒后台检查生效；长开应用超过节流窗口后确认能自动发现（可用临时把 interval 改 10 秒的本地构建验证并还原）。
- [ ] 提交：`git commit -m "feat(core): cadence-based periodic core update checks and release scripts"`。

### 任务 3.4：回滚后重启提示与基线同步

- [ ] `AppState.rollbackCoreUpdate` 成功后设置 `coreRollbackRestartPending = true`；`SettingsView` 更新卡显示「已回滚热更，重启后恢复内置基线」+「立即重启」按钮（复用 `restartApp()`）。
- [ ] 每次上游内核稳定发布后，人工将 `core/LVGUO_CORE_COMMIT` 与 `Vendor/liblvguo_core.dylib` 更新到该版本并随下一个应用版本打包；在 `core/patches` 上逐个 `git apply --check`。
- [ ] 提交：`git commit -m "fix(core): prompt restart after hot-core rollback"`。

---

## 阶段 4（P1-1）：第三方本地流式代理

> 这是较大的独立子系统；建议先完成阶段 1-3，再单独评审设计后实施。

**涉及文件：**
- 新增：`Sources/GuoDuoKit/OtherMediaProxy.swift`（基于 `NWListener` 的 localhost HTTP Range 代理）
- 修改：`Sources/GuoDuoKit/OtherSources.swift`（第三方 `Gear.mainUrl` 改为 `http://127.0.0.1:<port>/...`）
- 修改：`Sources/ReelMac/PlaybackEngine.swift`（识别本地代理 URL 失败时立即触发恢复，不走 40 秒退避）
- 修改：`Sources/GuoDuoKit/SourcePolicy.swift`（每个源可配置 `mediaUserAgent`/`mediaReferer`）
- 测试：新增 `Tests/ReelMacTests/OtherMediaProxyTests.swift`（用本地假上游验证 Range/302/403 Referer 回退）

**要求：**
- [ ] 代理只监听 `127.0.0.1`，随机端口，非本机来源拒绝；路径使用随机 token→目标 URL 映射，不开放任意 URL 转发（防 SSRF）。
- [ ] 支持 `HEAD`/`GET`/`Range`，透传 `Content-Range`/`Content-Length`/`Accept-Ranges`；上游 302 每跳走 `SSRFGuard`；固定 UA/Referer 来自策略，收到 403 时按参考实现换一次 Referer 重试。
- [ ] 连续失败的上游 host 走 `HostCooldown`；流结束/换集时清理映射；应用退出释放端口。
- [ ] 验收：西饭/河马各一集能经代理起播、拖动进度、暂停继续；杀掉代理监听后触发立即错误而不是卡 40 秒；`OtherSources.play` 返回地址不再直接暴露上游 URL。
- [ ] 测试：`./scripts/test.sh` 新增用例通过；`./scripts/build.sh`；`./scripts/smoke_test.sh --no-build`；真实播放由 UI 冒烟记录。
- [ ] 提交：`git commit -m "feat(others): localhost range proxy for third-party playback"`。

---

## 阶段 5（P1-2）：第三方清晰度与跨源恢复

**涉及文件：**
- 修改：`Sources/GuoDuoKit/OtherSources.swift`
- 修改：`Sources/ReelMac/AppState.swift`（第三方恢复路径）
- 测试：`Tests/ReelMacTests/ReelMacTests.swift`

- [ ] **步骤 1：清晰度推导测试**

```swift
func testDeriveOtherDefinition() {
    XCTAssertEqual(deriveOtherDefinition(width: 720, height: 1280), "720p")
    XCTAssertEqual(deriveOtherDefinition(width: 480, height: 854), "480p")
    XCTAssertEqual(deriveOtherDefinition(width: 0, height: 0), "自动")
}
```

- [ ] **步骤 2：实现**

- 按短边/分辨率推导 definition；上游返回多 URL/多码率字段时生成多个 `Gear`（保持当前单 URL 时只返回 1 个但 definition 正确）。
- `AppState.recoverFromPlaybackFailure` 对第三方源：先重新拉取详情获取新 URL（同一清晰度），失败后按「换源搜索同剧 → 提示」；不受核心 `online=1` 影响。确保 `preloadNextEpisodeIfNeeded` 不因 HEAD 阻塞。
- [ ] 运行 `./scripts/test.sh`、`./scripts/build.sh`、`./scripts/smoke_test.sh --no-build`，提交 `feat(others): derive definitions and add third-party recovery`。

---

## 阶段 6（P2-1）：片源策略强化

**涉及文件：** `Sources/GuoDuoKit/SourcePolicy.swift`、`Sources/GuoDuoKit/OtherSources.swift`、`Sources/ReelMac/AppState.swift`、`Tests/ReelMacTests/ReelMacTests.swift`

- [ ] 测试：`verify/load/snapshot` 在 `expiresAt` 已过期时使用内置策略并写日志（当前仅安装时校验）；`mediaHeaders` 字段可解码且旧策略缺省为空。
- [ ] 给 `SourcePolicyStore.snapshot()` 增加过期检查与自动回退内置策略；将 `AppPreferences.sourcePolicyURL` 默认值改为 `https://zlizpro.github.io/ReelMac/source-policy.json`；在 `pages/` 增加签名的初始策略文件，6 小时检查沿用现有逻辑。
- [ ] 将 `xifan/hema` 的 UA/Referer/超时/标题冲突列表迁移到策略 JSON，内置同名常量作为 fallback；策略更新后清理相关缓存。
- [ ] 验收：篡改策略被拒；过期策略回退内置并提示；离线仍可用内置策略；`./scripts/test.sh` 全绿。
- [ ] 提交：`git commit -m "feat(policy): enforce expiry and allow signed media header overrides"`。

---

## 阶段 7（P2-2）：AppState 拆分与设置页小项

**涉及文件：** `Sources/ReelMac/AppState.swift`（3774 行）、`Sources/ReelMac/SettingsView.swift`、`Sources/ReelMac/Pages.swift`

- [ ] **AppState 拆分（先测试后搬移）**：先把纯状态计算抽到独立可测类型：
  - `CoreUpdateCoordinator`（从 `startCoreUpdatePolling` / `checkCoreUpdate` / channel / rollback 提取，维护 `coreUpdateStatus`、`coreUpdateBusy`、`coreRestartPrompt`、自动重启倒计时）；
  - `DownloadCoordinator`（`downloadTasks`、`downloadSettings`、轮询与 `mutateDownloadSettings`）；
  - `AppState` 保留转发属性/方法，保证 View 不改调用点；每一步构建 + 测试 + UI 冒烟通过后再提交。
- [ ] 设置页小项：
  - 设置搜索：7 分类左侧 rail 上方加搜索框，输入关键词过滤卡片标题/子项并高亮；
  - 弹幕/环境光预览：在对应设置卡内嵌小型预览（复用现有 `DanmakuView` / `AmbientLightView`，不新增播放器实例）；
  - 关于/下载卡显示磁盘剩余空间：`URLResourceValues.volumeAvailableCapacityForImportantUsage` 格式化显示；
  - 新文案补 `en`/`zh-Hant` 翻译并跑 L10n 一致性检查（如有脚本）。
- [ ] 验收：`./scripts/test.sh`、`./scripts/build.sh`、`./scripts/smoke_test.sh --no-build` 全绿；UI 按 `references/ui-verification.md` 截图 + OCR 验证设置搜索/预览/磁盘空间三项；AppState 行数下降且无新增 `@Published` 语义变化。
- [ ] 提交按子项拆分：`refactor(appstate): extract core update coordinator`、`refactor(appstate): extract download coordinator`、`feat(settings): add search, live previews and disk free space`。

---

## 验证与发布门槛

每个阶段结束必须运行：

```bash
cd ~/dev/ReelMac
./scripts/test.sh
./scripts/build.sh
./scripts/smoke_test.sh --no-build
```

第三方片源改动额外用 `GuoDuoProbe` 或真实 UI 验证西饭/河马 browse→detail→play 各一例（西饭播放地址 302 跳转、河马锁定集显示）。
内核改动额外验证：官方 manifest 为最新且 notes 不是测试标记；`curl -s https://zlizpro.github.io/ReelMac/core-manifest.json` 的 version/abi/sig 正确；本地签名 1.5.3 测试清单可下载并在重启后加载，验证后清理 `core_hot` 恢复基线。
应用发布仍按 `reelmac-dev` 发布规则：先证据（测试/签名/sha256/Pages 部署）再宣称完成；未经用户明确要求不 push/tag/Release/版本号变更。

## 风险与注意事项

- 第三方接口无正式契约，数据校验变严可能把上游临时异常直接暴露为错误；需要保留「失败回退缓存 + 清晰错误」并用真实探测验证，不要只依赖 fixture。
- 本地流式代理涉及 SSRF、Range、端口生命周期和并发清理，必须先写代理单测和失败路径测试；代理 URL 使用一次性 token，禁止开放转发。
- 锁定集保留后，旧本地历史/远程详情数据可能没有 `locked` 字段；必须用可选字段和 Codable 默认值兼容，并检查 `RemoteContentAPI` 输出。
- 内核自动跟随上游存在补丁冲突和 JSON 字段变化风险：CI 只发现/建 issue，构建失败必须停下人工适配补丁；签名私钥只留在发布机。
- AppState 拆分是大范围重构，建议在功能稳定后单独分支进行，逐步搬移并保持 View 调用点不变，不与第三方逻辑改动混在同一批提交。
