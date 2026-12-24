<p align="center">
  <img src="docs/assets/app-icon.svg" width="112" alt="源浏览器图标">
</p>

<h1 align="center">源浏览器</h1>

<p align="center">
  <a href="#english">English</a> | 中文
</p>

<p align="center">
  在 LiveContainer 里浏览已添加源的全部 App<br>
  卡片列表 · 分类筛选 · 截图详情 · 已安装更新提醒
</p>

<p align="center">
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><strong>下载最新版</strong></a>
  · iOS 16+
  · <a href="https://github.com/HHYWYH/LC-Source-Browser">点个 Star 支持作者 ⭐</a>
</p>

<p align="center">
  <img src="docs/assets/screenshot.svg" width="320" alt="源浏览器界面截图">
</p>

## 功能

- 浏览 LiveContainer 已添加源中的全部 App，支持搜索、按源与分类筛选、排序和「仅看可更新」。
- 点击 App 查看截图、简介、最新版发布说明、版本历史（各版本发布说明可展开）与已安装状态，可直接调起主 LiveContainer 安装或更新。
- 自动对比已安装版本，可更新时显示徽标并发送本地通知；支持收藏与忽略指定版本。
- 自动检测源浏览器自身的新版本，也可在菜单中手动检查更新。

## 下载

到 [Releases](https://github.com/HHYWYH/LC-Source-Browser/releases) 下载（未签名，iOS 16+），有两种形态，功能相同：

- `LCSourcesPlugin.ipa`：独立 App，导入 LiveContainer 运行。推荐在主 LiveContainer 中多任务启动，点「安装 / 更新」时由主实例完成安装。
- `LCSourcesPlugin.dylib`：插件版，直接覆盖 LiveContainer 的「源」页面，打开源页面即浏览全部 App 并检测更新，无需单独打开 App。用法见下。

版本说明见 [CHANGELOG.md](CHANGELOG.md)。

## dylib 版用法

1. LiveContainer 设置里开启开发者模式，并打开「注入到 LiveContainer 自身」开关（`LCLoadTweaksToSelf`），重启 LiveContainer 使其生效。
2. 到「模块」页导入 `LCSourcesPlugin.dylib`（全局文件夹），点右上角签名按钮（Sign）签名。
3. 切到「源」页面即可使用；点右下角「LC 原生源页」可临时隐藏覆盖层，回到 LiveContainer 原生的源管理页（添加/删除源），切到其他标签页再回来恢复显示。

dylib 只在 LiveContainer 本体进程里激活：被全局注入到其他 guest App 时会立即返回，不显示界面、无轮询、零开销。收藏/忽略等偏好与 IPA 版分开保存。dylib 版没有本地通知与自身更新检查，进入源页面时以徽标提示可更新。

## 为什么同时有 App 和 tweak 两种形态

LiveContainer 的 tweak（dylib）默认只注入 guest App，但开启开发者模式的「注入到 LiveContainer 自身」后，全局插件也会加载进宿主进程，dylib 版正是靠这一点覆盖「源」页面。IPA 版不依赖该开关、也不受 LiveContainer 界面改版影响，作为稳定形态保留；两者共用同一套源解析、已安装扫描与更新判定代码。

- 收藏与忽略：详情页星标或长按卡片可收藏（分类行「收藏」筛选，收藏的更新在列表与通知中优先）；详情页或长按可「忽略此版本」，被忽略的更新不进可更新列表、不发通知，有更新版本发布后重新提醒，可取消忽略。收藏、忽略与排序选择保存在 UserDefaults。
- 版本历史：详情页列出源中全部版本（版本/构建/日期/大小，标注最新与已安装），带下载链接的版本可直接调起主 LiveContainer 安装，包括旧版本。

## 原理

guest App 运行时，LiveContainer 会设置环境变量 `LC_HOME_PATH`，指向 LiveContainer 原始的 HOME 目录。本 App 启动时：

1. 扫描 `$LC_HOME_PATH/Library/Preferences/*.plist`，找到含 `LCAltStoreSourceURLs` 键的 plist，读出已添加源的 URL 列表（AltStore 风格 JSON 源）。源列表只存在主 LiveContainer 的偏好设置里，副实例（LiveContainer2/3）读不到；因此每次成功读到源列表后，本 App 会把它缓存到 UserDefaults 和 App Group 的 `LiveContainer/SourceBrowser/sources.json`，在副实例里打开时自动用缓存显示（列表页会提示「源列表来自上次同步」）。所以先在主 LiveContainer 里打开一次本 App 同步，之后副实例里也能看到已添加源。
2. 扫描 `$LC_HOME_PATH/Documents/Applications/*.app/`，读每个 bundle 的 `Info.plist`（`CFBundleIdentifier` / `CFBundleShortVersionString` / `CFBundleVersion`）得到已安装列表；若存在 `LCAppInfo.plist` 且其中的 `LCOrignalBundleIdentifier`（注意原拼写）非空，优先用它作为 Bundle ID，因为 LiveContainer 可能改写过 bundle id。原始 ID、CFBundleIdentifier、文件夹名（去掉 `_<时间戳>` 后缀）都会记为别名，匹配时大小写与空格不敏感。
3. 源 JSON 带磁盘缓存（`Caches/SourceBrowser/sources/`，按源 URL 哈希命名，含 ETag/Last-Modified 元数据）：重新打开时先用上次源列表与已安装缓存立即显示列表，再做已安装扫描与后台并发刷新；源内容未变化（304 或内容哈希相同）时不重新发布列表，有缓存时仅在确有变化时于刷新结束发布一次（无缓存时渐进显示）；刷新走条件请求，超时 10 秒，下拉刷新强制拉取；某源刷新失败保留其缓存、不整表报错。条目派生字段构建时预计算、列表筛选/计数单次派生，条目构建与已安装扫描均在后台线程进行。并发拉取每个源的 JSON（也支持 LiveContainer 里以本地文件路径添加的源），解析 `apps[]`（兼容 `versions[]` 数组与 legacy 顶层 `version`/`downloadURL` 字段、`releaseDate`/`date`/`versionDate` 日期字段、截图字符串数组/对象数组/`{"iphone":[…],"ipad":[…]}` 设备分组格式、相对 URL 按源 URL 解析）。共享 App 存放在真实 App Group 的 `LiveContainer/Applications`；本 App 通过 LiveContainer 自身接口（`LCSharedUtils appGroupPath`）解析该路径再扫描——注意不能用写死的 group id 调 `containerURL(forSecurityApplicationGroupIdentifier:)`，LC 的 guest hook 会把非真实 group id 重定向到空目录。扫描结果与私有目录去重合并，同一 App 多份时以版本最高的一份判定更新。在主实例运行时，已安装列表还会缓存到 App Group 的 `LiveContainer/SourceBrowser/installed.json`（每次覆盖刷新），副实例读不到主实例私有目录时用缓存补齐；列表页会提示已安装列表包含缓存。右上角菜单「已安装识别诊断」可查看解析到的 App Group 路径、各目录扫描计数与已识别列表。
4. 按 Bundle ID 把源中 App 与已安装 App 匹配，取源中最高版本（版本比较：去 `v` 前缀、按 `.`/`-`/`_` 分段、数字段数值比较；版本相同再比 buildVersion）判定是否可更新。
5. 安装/更新通过深链 `livecontainer://install?url=<percent-encoded downloadURL>` 调起**主** LiveContainer 处理——只有主实例能安装/管理 App，副实例（`livecontainer2://`/`livecontainer3://`）只能启动 App，调起其安装只会提示「请在主 LiveContainer 中管理 App」。推荐用法：在主 LiveContainer 里长按本 App → 多任务（Multitask）启动，源可直接读取，点「安装/更新」由主实例完成安装。也可以先在主实例打开一次同步源列表，再把本 App 转换为共享 App（Shared App）后从副 LiveContainer（灰色图标）启动，点安装同样调起主实例；副实例里私有 App 的已安装状态来自上次在主实例同步的缓存。若直接在主 LiveContainer 里普通启动本 App，点安装时 LiveContainer 只会提示重启安装且不会排队，清除后台重启后也不会执行安装，深链无法安装；此时改用多任务启动，或在详情页点「下载 IPA 并分享安装」，下载后在分享菜单里选择 LiveContainer（也可存到文件 App）。调起失败时会弹窗说明并可复制下载链接手动安装；列表页右上角菜单「安装使用说明」也有同样说明。

## 构建

本工程用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 管理，仓库里只有 `project.yml` 和源码，没有 `.xcodeproj`。

### 方式一：GitHub Actions 出未签名 IPA（推荐，无需 Mac）

把本目录推到 GitHub 仓库，`.github/workflows/build-ipa.yml` 会在 macOS runner 上：

1. `brew install xcodegen` 并 `xcodegen generate` 生成工程；
2. `xcodebuild -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO` 构建；
3. 把 `.app` 打进 `Payload/` 生成未签名 `LCSourcesPlugin.ipa` 并作为 artifact 上传。

构建成功后 IPA 会作为 artifact 上传（`LCSourcesPlugin-ipa`），同时按 `project.yml` 中的版本号自动发布到 GitHub Releases（tag `v<版本号>`，说明取自 `RELEASE_NOTES.md`）。也可以在 Actions 页面手动 `workflow_dispatch` 触发。构建只在 `project.yml` 变化时自动触发。

### 方式二：本地 Mac

```bash
brew install xcodegen
xcodegen generate
open LCSourcesPlugin.xcodeproj   # 或 xcodebuild 构建 / 跑 LCSourcesPluginTests
```

Bundle ID 为 `com.jhon.lcsourcesplugin`，显示名「源浏览器」。

## 装进 LiveContainer

1. 拿到未签名 IPA 后，在 iPhone 上用 LiveContainer 打开/导入它（文件 App 里长按 IPA → 共享 → LiveContainer，或在 LiveContainer 内点「+」导入）。
2. 在 LiveContainer 里点开「源浏览器」运行。首次启动会请求通知权限（用于更新提醒），建议允许。
3. App 会自动读取 LiveContainer 已添加的源和已安装 App，下拉即可刷新。

## 首次使用与兜底

如果自动读取不到源或已安装列表（例如不在 LiveContainer 里运行、或 LC 版本改变了目录结构）：

- 点右上角「+」→「选择 LiveContainer 文件夹」，手动选 LiveContainer 的 Documents 文件夹（或直接选 `Applications` 文件夹、或 HOME 目录均可，App 会自动定位 `Applications`）。选择会以 security-scoped bookmark 持久化，下次启动自动恢复。
- 点右上角「+」→「手动添加源 URL」，粘贴任意 AltStore 风格源 JSON 的 URL。手动源与 LiveContainer 的源合并去重显示，可在同一菜单里移除。

仓库附带 `sample-source.json` 示例源（一个 `versions[]` 格式 App + 一个 legacy 格式 App），可托管后手动添加验证解析。

## 更新提醒机制与限制

- 检查时机：App 启动、下拉刷新、手动点刷新时重新拉源并比对；回到前台时立即重扫已安装列表并重新匹配（源的重新拉取仍有 60 秒节流）。在程序内点击安装/更新（包括「下载 IPA 并分享安装」）后，还会在约 60 秒内多次重扫已安装状态，安装完成即自动从可更新列表移除，无需手动刷新。
- 本地通知：新发现可更新时通过 `UNUserNotificationCenter` 发通知；已提醒过的 `bundleId + 新版本 + 构建号` 记录在 UserDefaults 中，不会重复提醒。
- 后台检查：已注册 `BGAppRefreshTask`（标识符 `com.jhon.lcsourcesplugin.refresh`，Info.plist 已声明 `BGTaskSchedulerPermittedIdentifiers` 与 `fetch`/`processing` 后台模式），约每 4 小时尝试一次。**但 guest App 在 LiveContainer 里的后台刷新受系统与宿主限制，触发时机不可靠，前台打开检查才是最可靠的提醒方式。**

## 已知限制

- 共享 App 目录通过 LiveContainer 自身接口解析真实 App Group 路径后自动扫描；若解析失败（LC 版本差异），菜单「已安装识别诊断」会显示路径与各目录计数，可据此反馈，或用手动选择文件夹兜底。
- 源 JSON 中没有 `downloadURL` 的 App 无法安装，只能查看介绍。
- 更新判定依赖源与已安装包的 Bundle ID 一致；被改过 Bundle ID 且 `LCAppInfo.plist` 缺失的 App 可能匹配不上。
- 除详情页「下载 IPA 并分享安装」会把 IPA 下载到临时目录供分享外，本 App 只做信息展示与跳转安装，不负责签名或注入，这些仍由 LiveContainer 完成。
- 在副 LiveContainer 里源列表与私有已安装列表来自上次同步缓存（见「原理」第 1、3 点）；在主实例里增删源或安装/卸载 App 后，需在主实例里打开一次本 App 才会更新缓存。

## 工程结构

```
project.yml                     XcodeGen 工程定义
LCSourcesPlugin/
  LCSourcesPluginApp.swift      @main 入口、后台任务注册、通知代理
  ContentView.swift             列表 / 搜索 / 筛选 / 添加源 / 选文件夹 / 安装使用说明
  InstallLauncher.swift         调起主 LiveContainer 安装（livecontainer://install）
  AppDetailView.swift           详情 sheet（信息胶囊、截图轮播/全屏查看、简介、安装深链、下载 IPA 分享）
  AppState.swift                ViewModel：合并源、拉取、更新判定、通知
  Models.swift                  AltStore 源模型与容错解码
  VersionComparator.swift       版本比较
  LiveContainerDiscovery.swift  LC_HOME_PATH / 源 URL / 已安装扫描、bookmark
  SourceService.swift           源 JSON 拉取
  NotificationManager.swift     更新本地通知（去重）
  Info.plist                    显示名、后台模式、BGTask 标识符
  Assets.xcassets/             App 图标（AppIcon，1024 单尺寸）
LCSourcesPluginTests/           单元测试（版本比较、源解码、更新判定）
sample-source.json              示例源
CHANGELOG.md                    版本更新日志
RELEASE_NOTES.md                当前版本 Release 说明（发布时用作说明正文）
scripts/validate.py             离线校验（示例源、project.yml、版本比较镜像用例）
Scripts/generate-app-icon.sh    构建前由内嵌 base64 生成 App 图标 PNG（仓库不存二进制文件）
.github/workflows/build-ipa.yml GitHub Actions 构建未签名 IPA
```

离线校验（无需 Xcode）：

```bash
python3 scripts/validate.py
```


---

<h1 align="center" id="english">Source Browser</h1>

<p align="center">
  Browse every app from your added sources inside LiveContainer<br>
  Card list · Category filters · Screenshot details · Installed-app update alerts
</p>

<p align="center">
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><strong>Download the latest release</strong></a>
  · iOS 16+
  · <a href="https://github.com/HHYWYH/LC-Source-Browser">Star on GitHub ⭐</a>
</p>

The UI is available in Chinese and English and follows your system language automatically.

## Features

- Browse all apps from the sources added in LiveContainer, with search, source/category filters, sorting, and an "Updates Only" toggle.
- Tap an app to see screenshots, description, the latest release notes, version history (each version's notes can be expanded), and installed state; install or update directly via the primary LiveContainer.
- Installed versions are compared automatically; updates show a badge and a local notification. Favorites and ignoring a specific version are supported.
- Checks for new versions of Source Browser itself automatically, or manually from the menu.

## Download

Download from [Releases](https://github.com/HHYWYH/LC-Source-Browser/releases) (unsigned, iOS 16+). Two forms, same features:

- `LCSourcesPlugin.ipa`: a standalone app imported into LiveContainer. Recommended: launch it in Multitask mode in the primary LiveContainer so the primary instance handles Install/Update.
- `LCSourcesPlugin.dylib`: a plugin that overlays LiveContainer's Sources tab — open the Sources tab to browse all apps and check for updates, no separate app needed. See below.

See [CHANGELOG.md](CHANGELOG.md) for version history.

## Using the dylib edition

1. In LiveContainer settings, enable Developer Mode and turn on "Inject into LiveContainer itself" (`LCLoadTweaksToSelf`), then restart LiveContainer.
2. On the Tweaks （模块） tab, import `LCSourcesPlugin.dylib` into the global folder and tap Sign (top right).
3. Switch to the Sources tab to use it. Tap "LC Sources" at the bottom right to temporarily hide the overlay and return to LiveContainer's native source management page (add/remove sources); switch to another tab and back to show it again.

The dylib only activates in the LiveContainer host process: when globally injected into other guest apps it returns immediately — no UI, no polling, zero overhead. Favorites/ignored-version preferences are stored separately from the IPA edition. The dylib edition has no local notifications or self-update check; updates are shown with a badge when you enter the Sources tab.

## Why both an app and a tweak?

LiveContainer tweaks (dylibs) normally only inject into guest apps, but with Developer Mode's "Inject into LiveContainer itself", global plugins also load into the host process — that's what lets the dylib edition overlay the Sources tab. The IPA edition doesn't depend on that switch and isn't affected by LiveContainer UI changes, so it stays as the stable form. Both share the same source parsing, installed-app scanning, and update detection code.

- Favorites & ignoring: star on the detail page or long-press a card to favorite (filter via the Favorites chip; favorite updates come first in the list and notifications). Ignore a version from the detail page or long-press menu: ignored updates leave the updates list and don't notify, remind again when a newer version ships, and can be unignored. Favorites, ignored versions, and sort order are stored in UserDefaults.
- Version history: the detail page lists every version in the source (version/build/date/size, marking latest and installed); versions with a download link can be installed via the primary LiveContainer, including older versions.

## How it works

When a guest app runs, LiveContainer sets the `LC_HOME_PATH` environment variable pointing at LiveContainer's original HOME directory. On launch, this app:

1. Scans `$LC_HOME_PATH/Library/Preferences/*.plist` for the plist containing the `LCAltStoreSourceURLs` key and reads the added source URLs (AltStore-style JSON sources). The source list only exists in the primary LiveContainer's preferences; secondary instances (LiveContainer2/3) can't read it. So after each successful read, the app caches the list in UserDefaults and in the App Group at `LiveContainer/SourceBrowser/sources.json`; in a secondary instance it displays from that cache (the list notes "Source list from last sync"). Open the app once in the primary LiveContainer to sync, and secondary instances will show your sources too.
2. Scans `$LC_HOME_PATH/Documents/Applications/*.app/`, reading each bundle's `Info.plist` (`CFBundleIdentifier` / `CFBundleShortVersionString` / `CFBundleVersion`) for the installed list. If `LCAppInfo.plist` exists and its `LCOrignalBundleIdentifier` (original spelling) is non-empty, that is preferred as the Bundle ID, since LiveContainer may have rewritten it. The original ID, `CFBundleIdentifier`, and folder name (minus the `_<timestamp>` suffix) are all kept as aliases; matching is case- and space-insensitive.
3. Source JSON is disk-cached (`Caches/SourceBrowser/sources/`, named by source-URL hash, with ETag/Last-Modified metadata): on reopen, the list shows immediately from the last source list and installed cache, then the installed scan and background concurrent refresh run. Unchanged sources (304 or identical content hash) don't republish the list; with a cache, the list republishes once at the end only if something actually changed (progressively when there's no cache). Refresh uses conditional requests with a 10-second timeout; pull-to-refresh forces a fetch. A source that fails to refresh keeps its cache instead of erroring the whole list. Derived entry fields are precomputed at build time, list filtering/counting is a single derivation pass, and entry building plus the installed scan run off the main thread. Each source's JSON is fetched concurrently (sources added in LiveContainer as local file paths are also supported) and `apps[]` is parsed tolerantly (both `versions[]` arrays and legacy top-level `version`/`downloadURL`, `releaseDate`/`date`/`versionDate` fields, screenshot string/object arrays and `{"iphone":[...],"ipad":[...]}` device-grouped formats; relative URLs resolve against the source URL). Shared apps live in the real App Group under `LiveContainer/Applications`; the app resolves that path through LiveContainer's own interface (`LCSharedUtils appGroupPath`) before scanning — note you must not call `containerURL(forSecurityApplicationGroupIdentifier:)` with a hardcoded group ID, because LC's guest hook redirects non-real group IDs to an empty folder. Scan results are merged and de-duplicated with the private directory; when multiple copies of an app exist, the highest version decides updates. In the primary instance, the installed list is also cached to the App Group at `LiveContainer/SourceBrowser/installed.json` (overwritten each time), so secondary instances that can't read the primary's private directory can fill in from cache; the list notes when the installed list includes cache. The "Installed Detection Diagnostics" menu (top right) shows the resolved App Group path, per-folder scan counts, and the detected list.
4. Source apps are matched to installed apps by Bundle ID, and the highest version in the source decides whether an update is available (version comparison: strip the `v` prefix, split on `.`/`-`/`_`, compare numeric segments numerically; buildVersion breaks ties).
5. Install/Update invokes the **primary** LiveContainer via the deep link `livecontainer://install?url=<percent-encoded downloadURL>` — only the primary instance can install/manage apps; secondary instances (`livecontainer2://`/`livecontainer3://`) can only launch apps, and invoking install on them just prompts to manage apps in the primary LiveContainer. Recommended: in the primary LiveContainer, long-press this app → Multitask launch; sources read directly and Install/Update is handled by the primary instance. Alternatively, open the app once in the primary instance to sync the source list, convert it to a Shared App, and launch it from a secondary LiveContainer (gray icon); Install still invokes the primary instance, and private apps' installed state there comes from the last primary-instance sync cache. If launched normally (non-multitask) in the primary LiveContainer, tapping Install only prompts to restart for installation without queuing anything, and restarting won't install either — the deep link can't work. Use Multitask mode instead, or tap "Download IPA & Share to Install" on the detail page and choose LiveContainer in the share sheet (or save to Files). If invoking fails, an alert explains and lets you copy the download link to install manually; the same explanation is under "How to Install" in the list's top-right menu.

## Building

The project is managed with [XcodeGen](https://github.com/yonaskolb/XcodeGen); the repo contains only `project.yml` and sources, no `.xcodeproj`.

### Option 1: GitHub Actions unsigned IPA (recommended, no Mac needed)

Push this directory to a GitHub repo and `.github/workflows/build-ipa.yml` will, on a macOS runner:

1. `brew install xcodegen` and `xcodegen generate` the project;
2. Build with `xcodebuild -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO`;
3. Package the `.app` into `Payload/` as an unsigned `LCSourcesPlugin.ipa` and upload it as an artifact.

On success the IPA is uploaded as an artifact (`LCSourcesPlugin-ipa`) and automatically published to GitHub Releases using the version in `project.yml` (tag `v<version>`, notes from `RELEASE_NOTES.md`). You can also trigger it manually with `workflow_dispatch` on the Actions page. Builds auto-trigger only when `project.yml` changes.

### Option 2: Local Mac

```bash
brew install xcodegen
xcodegen generate
open LCSourcesPlugin.xcodeproj   # or build / run LCSourcesPluginTests with xcodebuild
```

Bundle ID is `com.jhon.lcsourcesplugin`, display name 源浏览器 (Source Browser).

## Installing into LiveContainer

1. With the unsigned IPA, open/import it with LiveContainer on your iPhone (long-press the IPA in Files → Share → LiveContainer, or tap "+" inside LiveContainer to import).
2. Open 源浏览器 (Source Browser) in LiveContainer. On first launch it asks for notification permission (for update alerts) — allowing it is recommended.
3. The app automatically reads LiveContainer's added sources and installed apps; pull to refresh.

## First use & fallbacks

If sources or the installed list can't be read automatically (e.g. not running inside LiveContainer, or an LC version changed the folder layout):

- Tap "+" (top right) → "Choose LiveContainer Folder" and manually pick LiveContainer's Documents folder (or the `Applications` folder, or the HOME directory — the app locates `Applications` automatically). The choice persists via a security-scoped bookmark and is restored on next launch.
- Tap "+" (top right) → "Add Source URL Manually" and paste any AltStore-style source JSON URL. Manual sources merge and de-duplicate with LiveContainer's sources and can be removed from the same menu.

The repo includes `sample-source.json` (one `versions[]`-format app + one legacy-format app); host it and add it manually to verify parsing.

## Update alerts: mechanism & limits

- When checks run: sources are refetched and compared on app launch, pull-to-refresh, and manual refresh; returning to the foreground immediately rescans the installed list and re-matches (source refetch still has a 60-second throttle). After tapping Install/Update in the app (including "Download IPA & Share to Install"), installed state is rescanned several times over ~60 seconds, so a finished install leaves the updates list automatically without manual refresh.
- Local notifications: newly found updates notify via `UNUserNotificationCenter`; already-notified `bundleId + new version + build` pairs are recorded in UserDefaults and won't repeat.
- Background checks: a `BGAppRefreshTask` is registered (identifier `com.jhon.lcsourcesplugin.refresh`; Info.plist declares `BGTaskSchedulerPermittedIdentifiers` and `fetch`/`processing` background modes), attempting roughly every 4 hours. **But background refresh for guest apps inside LiveContainer is limited by the system and host, so timing is unreliable — opening the app in the foreground is the most reliable way to check.**

## Known limitations

- The shared-apps folder is scanned after resolving the real App Group path through LiveContainer's own interface; if resolution fails (LC version differences), "Installed Detection Diagnostics" in the menu shows the path and per-folder counts for reporting, or use manual folder selection as a fallback.
- Apps without a `downloadURL` in the source JSON can't be installed, only viewed.
- Update detection relies on the source and installed package sharing a Bundle ID; apps with a changed Bundle ID and no `LCAppInfo.plist` may not match.
- Apart from "Download IPA & Share to Install" on the detail page (which downloads the IPA to a temp folder for sharing), the app only displays information and hands off installation; signing and injection remain LiveContainer's job.
- In a secondary LiveContainer, the source list and private installed list come from the last sync cache (see How it works, points 1 and 3); after adding/removing sources or installing/uninstalling apps in the primary instance, open this app once there to update the cache.

## Project structure

```
project.yml                     XcodeGen project definition
LCSourcesPlugin/
  LCSourcesPluginApp.swift      @main entry, background task registration, notification delegate
  ContentView.swift             List / search / filters / add source / folder picker / install guide
  InstallLauncher.swift         Invoke primary LiveContainer install (livecontainer://install)
  AppDetailView.swift           Detail sheet (info chips, screenshot carousel/fullscreen, about, install deep link, download-IPA share)
  AppState.swift                ViewModel: merge sources, fetch, update detection, notifications
  Models.swift                  AltStore source models & tolerant decoding
  VersionComparator.swift       Version comparison
  LiveContainerDiscovery.swift  LC_HOME_PATH / source URLs / installed scan, bookmark
  SourceService.swift           Source JSON fetching
  NotificationManager.swift     Update local notifications (de-duplicated)
  Info.plist                    Display name, background modes, BGTask identifier
  Assets.xcassets/             App icon (AppIcon, single 1024 size)
LCSourcesPluginTests/           Unit tests (version comparison, source decoding, update detection)
sample-source.json              Sample source
CHANGELOG.md                    Version changelog
RELEASE_NOTES.md                Current release notes (used as the release body when publishing)
scripts/validate.py             Offline checks (sample source, project.yml, version-comparison mirror cases)
Scripts/generate-app-icon.sh    Generates the app icon PNG from embedded base64 before building (no binaries in repo)
.github/workflows/build-ipa.yml GitHub Actions unsigned-IPA build
```

Offline checks (no Xcode needed):

```bash
python3 scripts/validate.py
```
