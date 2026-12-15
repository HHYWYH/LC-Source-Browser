## 源浏览器 v1.14

- 修复自身检查更新失败。
- 检查更新失败时显示具体原因。
- 新增 dylib 版 `LCSourcesPlugin.dylib`：覆盖 LiveContainer「源」页面浏览与检测更新（需开启开发者模式「注入到 LiveContainer 自身」，模块页导入并签名）。
- dylib 版优化：源列表直读并实时同步增删、「源」标签显示可更新数量角标、标签识别更稳。
