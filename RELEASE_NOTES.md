## 源浏览器 v1.15

- 新增 dylib 版 `LCSourcesPlugin.dylib`：覆盖 LiveContainer「源」页面浏览与检测更新，带可更新数量角标（需开启开发者模式「注入到 LiveContainer 自身」，模块页全局导入并签名）。
- dylib 版源列表直读并实时同步增删，标题与按钮同高对齐。
- 修复自身检查更新失败，失败时显示具体原因。
