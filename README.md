<p align="center">
  <img src="docs/assets/app-icon.svg" width="112" alt="源浏览器图标">
</p>

<h1 align="center">源浏览器</h1>

<p align="center">
  在 LiveContainer 里浏览已添加源的全部 App<br>
  卡片列表 · 分类筛选 · 截图详情 · 已安装更新提醒
</p>

<p align="center">
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><img src="https://img.shields.io/github/v/release/HHYWYH/LC-Source-Browser?style=flat-square" alt="Release"></a>
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><img src="https://img.shields.io/github/downloads/HHYWYH/LC-Source-Browser/total?style=flat-square" alt="Downloads"></a>
  <a href="https://github.com/HHYWYH/LC-Source-Browser/stargazers"><img src="https://img.shields.io/github/stars/HHYWYH/LC-Source-Browser?style=flat-square" alt="Stars"></a>
  <img src="https://img.shields.io/badge/platform-iOS%2016%2B-lightgrey?style=flat-square" alt="Platform">
</p>

<p align="center">
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><strong>下载最新版</strong></a>
  · 界面语言跟随系统（中文 / English）
  · 已在 iOS 27.2.1–27.3.1 上测试
</p>

<p align="center">
  中文 | <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="docs/assets/screenshot.svg" width="320" alt="源浏览器界面截图">
</p>

## 功能

- 浏览 LiveContainer 已添加源中的全部 App，支持搜索、按源与分类筛选、排序和「仅看可更新」；在列表上左右滑动可循环切换分类（已安装 / 收藏 / 全部 / 各分类）。
- 点击 App 查看截图、简介、最新版发布说明、版本历史（各版本发布说明可展开）与已安装状态，可直接调起主 LiveContainer 安装或更新。
- 自动对比已安装版本，可更新时显示徽标并发送本地通知；支持收藏与忽略指定版本，菜单里可一键忽略全部更新、或清除全部忽略。
- 自动检测源浏览器自身的新版本，也可在菜单中手动检查更新。
- 界面语言跟随系统（中文 / English），IPA 显示名同样跟随（源浏览器 / Source Browser）。
- dylib 版独有：自下载安装——点安装后在当前页下载，按钮显示环形进度、点按可取消，下载完交 LiveContainer 官方安装选项确认，不先跳 App 页；添加源时同步到 LiveContainer 原生源页（删除源仍在原生源页操作）；「LC 原生源页」按钮可拖动到顺手的位置。
- 历史记录（备份 / 恢复）：见下节。

<p align="center">
  <img src="docs/screenshots/IMG_4425.png" width="200" alt="右上角菜单">
</p>
<p align="center"><sub>右上角菜单：手动添加源、历史记录（备份 / 恢复）、清除全部忽略等</sub></p>

## 历史记录（备份 / 恢复）

菜单「历史记录（备份 / 恢复）」自动留存两类记录，换机、重装或应用丢失后可一键恢复：

- **历史源**：添加过的源自动记录（名称 + URL）；「一键添加全部历史源」逐个加回并同步到原生源页。
- **历史安装**：应用被扫描确认装上后自动记录（点安装/下载本身不记录，装完扫到才记），卸载后记录保留；「一键逐个重装未安装」逐个下载安装，等上一个装好再发下一个。
- **备份文件**：导出/导入紧凑 JSON 备份，只含源 + 安装记录（不含黑名单）；导入时清除对应应用的黑名单，记录正常恢复。
- **黑名单**：删除历史安装记录后进入历史黑名单，扫描不会把它加回；左滑「取消黑名单」可恢复记录，左滑「彻底删除」则回到未收录状态、等同从来没安装过——当前已安装的在卸载前不会重新收录，卸载后再装按第一次安装重新记录。
- 历史安装与历史黑名单两个列表都可收起 / 展开。

<p align="center">
  <img src="docs/screenshots/IMG_4426.png" width="200" alt="历史记录与历史源">
  <img src="docs/screenshots/IMG_4427.png" width="200" alt="历史安装">
  <img src="docs/screenshots/IMG_4428.png" width="200" alt="历史黑名单">
</p>
<p align="center"><sub>历史记录：导出/导入备份、一键添加历史源、一键逐个重装；历史安装与历史黑名单列表可收起 / 展开</sub></p>

## 下载

到 [Releases](https://github.com/HHYWYH/LC-Source-Browser/releases) 下载（未签名，iOS 16+），有两种形态，核心功能相同；自下载安装与添加源同步到原生源页为 dylib 版独有：

- `LCSourcesPlugin.ipa`：独立 App，导入 LiveContainer 运行。推荐在主 LiveContainer 中多任务启动，点「安装 / 更新」时由主实例完成安装。
- `LCSourcesPlugin.dylib`：插件版，直接覆盖 LiveContainer 的「源」页面，打开源页面即浏览全部 App 并检测更新，无需单独打开 App。用法见下。

版本说明见 [CHANGELOG.md](CHANGELOG.md)。

## dylib 版用法

1. LiveContainer 设置里开启开发者模式，并打开「注入到 LiveContainer 自身」开关（`LCLoadTweaksToSelf`），重启 LiveContainer 使其生效。
2. 到「模块」页导入 `LCSourcesPlugin.dylib`（全局文件夹），点右上角签名按钮（Sign）签名——**不签名会报 `code signature invalid` 无法加载**。
3. 切到「源」页面即可使用；点「LC 原生源页」按钮可临时隐藏覆盖层，回到 LiveContainer 原生的源管理页（删除源在此操作），切到其他标签页再回来恢复显示；该按钮可拖动，位置会被记住。在插件里添加的源会自动同步到原生源页。

dylib 只在 LiveContainer 本体进程里激活：被全局注入到其他 guest App 时会立即返回，不显示界面、无轮询、零开销。收藏/忽略等偏好与 IPA 版分开保存。dylib 版没有本地通知与自身更新检查，进入源页面时以徽标提示可更新。

## 为什么同时有 App 和 tweak 两种形态

LiveContainer 的 tweak（dylib）默认只注入 guest App，但开启开发者模式的「注入到 LiveContainer 自身」后，全局插件也会加载进宿主进程，dylib 版正是靠这一点覆盖「源」页面。IPA 版不依赖该开关、也不受 LiveContainer 界面改版影响，作为稳定形态保留；两者共用同一套源解析、已安装扫描与更新判定代码。

- 收藏与忽略：详情页星标或长按卡片可收藏（分类行「收藏」筛选，收藏的更新在列表与通知中优先）；详情页或长按可「忽略此版本」，被忽略的更新不进可更新列表、不发通知，有更新版本发布后重新提醒，可取消忽略。收藏、忽略与排序选择保存在 UserDefaults。
- 版本历史：详情页列出源中全部版本（版本/构建/日期/大小，标注最新与已安装），带下载链接的版本可直接调起主 LiveContainer 安装，包括旧版本。

同作者的另一个插件：[LC高级后台](https://github.com/HHYWYH/LC-Advanced-Background)——LiveContainer 多任务的 iOS 式卡片后台，含长按窗口模式。

## 原理

guest App 运行时，LiveContainer 会设置环境变量 `LC_HOME_PATH`，指向 LiveContainer 原始的 HOME 目录。本 App 启动时：

1. 扫描 `$LC_HOME_PATH/Library/Preferences/*.plist`，找到含 `LCAltStoreSourceURLs` 键的 plist，读出已添加源的 URL 列表（AltStore 风格 JSON 源）。源列表只存在主 LiveContainer 的偏好设置里，副实例（LiveContainer2/3）读不到；因此每次成功读到源列表后，本 App 会把它缓存到 UserDefaults 和 App Group 的 `LiveContainer/SourceBrowser/sources.json`，在副实例里打开时自动用缓存显示（列表页会提示「源列表来自上次同步」）。所以先在主 LiveContainer 里打开一次本 App 同步，之后副实例里也能看到已添加源。
2. 扫描 `$LC_HOME_PATH/Documents/Applications/*.app/`，读每个 bundle 的 `Info.plist`（`CFBundleIdentifier` / `CFBundleShortVersionString` / `CFBundleVersion`）得到已安装列表；若存在 `LCAppInfo.plist` 且其中的 `LCOrignalBundleIdentifier`（注意原拼写）非空，优先用它作为 Bundle ID，因为 LiveContainer 可能改写过 bundle id。原始 ID、CFBundleIdentifier、文件夹名（去掉 `_<时间戳>` 后缀）都会记为别名，匹配时大小写与空格不敏感。
3. 源 JSON 带磁盘缓存（`Caches/SourceBrowser/sources/`，按源 URL 哈希命名，含 ETag/Last-Modified 元数据）：重新打开时先用上次源列表与已安装缓存立即显示列表，再做已安装扫描与后台并发刷新；源内容未变化（304 或内容哈希相同）时不重新发布列表，有缓存时仅在确有变化时于刷新结束发布一次（无缓存时渐进显示）；刷新走条件请求，超时 10 秒，下拉刷新强制拉取；某源刷新失败保留其缓存、不整表报错。条目派生字段构建时预计算、列表筛选/计数单次派生，条目构建与已安装扫描均在后台线程进行。并发拉取每个源的 JSON（也支持 LiveContainer 里以本地文件路径添加的源），解析 `apps[]`（兼容 `versions[]` 数组与 legacy 顶层 `version`/`downloadURL` 字段、`releaseDate`/`date`/`versionDate` 日期字段、截图字符串数组/对象数组/`{"iphone":[…],"ipad":[…]}` 设备分组格式、相对 URL 按源 URL 解析）。共享 App 存放在真实 App Group 的 `LiveContainer/Applications`；本 App 通过 LiveContainer 自身接口（`LCSharedUtils appGroupPath`）解析该路径再扫描——注意不能用写死的 group id 调 `containerURL(forSecurityApplicationGroupIdentifier:)`，LC 的 guest hook 会把非真实 group id 重定向到空目录。扫描结果与私有目录去重合并，同一 App 多份时以版本最高的一份判定更新。在主实例运行时，已安装列表还会缓存到 App Group 的 `LiveContainer/SourceBrowser/installed.json`（每次覆盖刷新），副实例读不到主实例私有目录时用缓存补齐；列表页会提示已安装列表包含缓存。右上角菜单「已安装识别诊断」可查看解析到的 App Group 路径、各目录扫描计数与已识别列表。
4. 按 Bundle ID 把源中 App 与已安装 App 匹配，取源中最高版本（版本比较：去 `v` 前缀、按 `.`/`-`/`_` 分段、数字段数值比较；版本相同再比 buildVersion）判定是否可更新。
5. 安装/更新分两种路径：dylib 版先自行把 IPA 下载到临时目录（按钮环形进度、点按取消），再以 `file://` 深链交接给 LiveContainer——LC 跳过下载、切到 App 页并弹出官方替换/安装选项，下载过程不离开源页面；IPA 版通过深链 `livecontainer://install?url=<percent-encoded downloadURL>` 调起**主** LiveContainer 处理——只有主实例能安装/管理 App，副实例（`livecontainer2://`/`livecontainer3://`）只能启动 App，调起其安装只会提示「请在主 LiveContainer 中管理 App」。推荐用法：在主 LiveContainer 里长按本 App → 多任务（Multitask）启动，源可直接读取，点「安装/更新」由主实例完成安装。也可以先在主实例打开一次同步源列表，再把本 App 转换为共享 App（Shared App）后从副 LiveContainer（灰色图标）启动，点安装同样调起主实例；副实例里私有 App 的已安装状态来自上次在主实例同步的缓存。若直接在主 LiveContainer 里普通启动本 App，点安装时 LiveContainer 只会提示重启安装且不会排队，清除后台重启后也不会执行安装，深链无法安装；此时改用多任务启动，或在详情页点「下载 IPA 并分享安装」，下载后在分享菜单里选择 LiveContainer（也可存到文件 App）。调起失败时会弹窗说明并可复制下载链接手动安装；列表页右上角菜单「安装使用说明」也有同样说明。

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

Bundle ID 为 `com.jhon.lcsourcesplugin`，显示名跟随系统语言（源浏览器 / Source Browser）。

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
- 下载只发生在三处：dylib 版自下载安装（下载到临时目录后以 `file://` 交接 LiveContainer）、详情页「下载 IPA 并分享安装」、历史记录一键重装。本 App 不负责签名或注入，安装确认与签名仍由 LiveContainer 官方流程完成。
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
