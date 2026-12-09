# 更新日志

## v1.9

- 修复共享 App 识别不到：通过 LiveContainer 自身接口解析真实 App Group 路径，扫描其中的 `LiveContainer/Applications`（此前写死的 group id 被 LC 重定向到空目录）。
- 已安装列表跨实例同步缓存：在主 LiveContainer 打开一次后，副实例也能识别主实例的私有已安装 App（缓存每次在主实例扫描时覆盖刷新）。
- Bundle ID 匹配更宽容：原始 ID、CFBundleIdentifier、文件夹名等别名均可匹配，大小写与首尾空格不敏感。
- 分类筛选行最前新增「已安装」chip（带数量），可只看已安装的 App。
- 新增「已安装识别诊断」：菜单里可查看 App Group 路径、各目录扫描计数与已识别列表，方便反馈漏识别。

## v1.8

- 回退 v1.7「退出并返回 LiveContainer」入口：实测重启后不会执行安装，无实际作用。安装请用多任务模式或「下载 IPA 并分享安装」。

## v1.7

- 列表页右上角菜单新增「退出并返回 LiveContainer」：通过 LiveContainer 自身的重启机制自动退出并回到主界面（多任务模式下请直接关闭窗口）。

## v1.6

- 列表页右上角菜单新增「支持作者 · GitHub 点 Star」入口，方便访问 GitHub 仓库支持项目。

## v1.5

- 源列表跨实例同步缓存：源列表缓存到 App Group，在 LiveContainer2 里启动也能看到已添加源（需先在主 LiveContainer 打开一次同步）。
- 详情页新增「下载 IPA 并分享安装」兜底，解决主 LiveContainer 普通启动时深链无法安装的问题。
- 安装说明统一更新：推荐多任务启动。

## v1.4

- 修复安装调起方向：安装只调起主 LiveContainer（`livecontainer://`），副实例只能启动 App、不能安装。
- 菜单新增「安装使用说明」。

## v1.3

- 新增 App 图标（蓝紫渐变 + App 网格 + 放大镜），构建时自动生成。
- 安装调起改为独立的 InstallLauncher（后于 v1.4 修正方向）。

## v1.2

- AltGallery 风格改版：卡片式列表、分类筛选 chips、详情页信息胶囊、截图轮播移到简介之前并支持全屏查看。

## v1.1

- 兼容性加固：`releaseDate` 日期字段、设备分组截图、本地文件源、共享 App（App Group）扫描、重复条目修复。

## v1.0

- 首个版本：自动读取 LiveContainer 已添加源并展示全部 App、详情介绍与截图、已安装程序更新徽标与本地通知、手动选文件夹/添加源 URL 兜底。
