# 画质漫画 · 安装包

版本：iOS 当前 **`1.9.96 (107)`**（安卓源码同步，包暂停发布，最后双端同发为 1.9.92）。

## 下载

| 平台 | 位置 | 大小 |
|---|---|---|
| iOS | 本目录 `EnhanceComic-iOS-v1.9.96.ipa`（未签名，需 Sideloadly / AltStore 签名）；也可到 [Release 页 → v1.9.96](https://github.com/xieanranya/yidumanhua-gerenchuangjianban/releases) | 10.8 MB |
| Android | 暂停发版；历史包见 [Release 页](https://github.com/xieanranya/yidumanhua-gerenchuangjianban/releases)（最后双端版 v1.9.92） | — |

## 版本历史

- **v1.9.96 (107) iOS**：收藏与源站双向联动修复（账号页 canFavorites 补传 / 禁漫 folder_id=null → 0 / 只列真实现收藏列表的源）+ 收藏图标改心形 + 移除追更（详情🔔/首页有更新/WebDAV 订阅段）
- **v1.9.95 (106) iOS**：收藏管理页（「我的」→ 收藏，按源分类、已登录排前）+ 收藏报错修复（引擎 run() 收口把 JSC 原生 JSON 解析错误翻译成中文，源中文错误保留；详情页收藏提示走 friendlyError）
- **v1.9.94 (105) iOS**：仅 WiFi 下载 / 条漫自动滚动（速度可调）/ 追更检测（首页「有更新」）/ WebDAV 同步（阅读记录+追更订阅）
- **v1.9.93 (104) iOS**：源收藏全链路（详情 ♥ 收藏 / 账号页与收藏列表）
- **v1.9.92 (103) 双端**：新增 nhentai 源（v2 API / 网页登录 / 收藏读写）
- **v1.9.89 (100) 双端**：上色闪退第二轮——onnxruntime 换官方 apple 构建 1.20.0
- **v1.9.88 (99) 双端**：修复黑白上色闪退（ORT 会话保守化 + 崩溃熔断）
- **v1.9.87 (98) 双端**：排行榜升一级 Tab，发现降级首页入口
- **v1.9.86 (97) 双端**：下载中心进「我的」页 + 导出（整本 CBZ / 单张 JPG·PNG·WebP）
- **v1.9.85 (96) 双端**：新增漫画下载（离线阅读，最多 5 本并行、断点续传、禁漫乱序还原）

## 校验（v1.9.95）

| 检查项 | 结果 |
|---|---|
| iOS CFBundleShortVersionString / CFBundleVersion | `1.9.96` / `107` |
| 包内 bundle.js md5 | `785ed353ebbdba4dec32511bc3195046`（与 src-engine 一致） |
| CI | success |
