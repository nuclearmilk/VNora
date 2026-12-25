# VNora

[English](./readme-en.md)

**VNora** 是一款采用 Google Material 3 Expressive（莫奈晴空磨砂 / 极光光晕流光）设计语言的独立第三方 [VNDB](https://vndb.org/)（Visual Novel Database，视觉小说数据库）Flutter 客户端。

> 注：本项目早期基础架构源于开源项目 [sunxibing114514/VNclient](https://github.com/sunxibing114514/VNclient)，在长期深度重构、UI 全面革新及大量独占功能迭代后，现作为独立项目 **VNora** 继续演进。部分代码由 AI 辅助生成与重构。

---

## 📱 界面预览与交互演示

<p align="center">
  <img src="docs/showcase/vnora-demo.gif" alt="VNora 实机交互演示动画" width="280" />
</p>

| 晴空莫奈 · 首页 | 搜索与 Gemini 流光 | 列表滑动胶囊 | 深色 · 极光光晕 | 0% 透明度无边框 |
| :---: | :---: | :---: | :---: | :---: |
| <img src="docs/showcase/showcase-home-light.png" alt="晴空莫奈首页" width="180" /> | <img src="docs/showcase/showcase-search-glow.png" alt="搜索与 Gemini 流光" width="180" /> | <img src="docs/showcase/showcase-list-capsule.png" alt="列表与同步滑动胶囊" width="180" /> | <img src="docs/showcase/showcase-settings-dark-aurora.png" alt="深色极光光晕模式" width="180" /> | <img src="docs/showcase/showcase-settings-zero-opacity.png" alt="0% 透明去边框模式" width="180" /> |

---

## ✨ 功能特性

### 1. 视觉小说（VN）详情、跨站搜索与原生统计
- **完整作品信息**：涵盖开发商（支持多厂商一键跳转）、发行商、关系作品、标签（支持内容/技术/色情分类与剧透等级过滤）、懒加载出场角色、制作人员（按剧本/美术/音乐/配音等职位折叠展示）、发行版本、原画截图预览与外部链接；简介支持 **VNDB BBCode 富文本渲染**（剧透点击展开、链接内嵌浏览、原生选中与长按复制）。
- **VN 详情页分享二级菜单与原创 9 站点跨站搜索**：
  - 点击详情页右上角分享图标弹出二级菜单，支持 **「复制 VN 链接」** 与 **「跳转外部网站（跨站搜索）」**。
  - 内置 9 个站点流式直达：**鲲galgame、失落小站、一起萌、稻荷、SearchGal、TouchGal、2DFan、Moyu、Bangumi**；支持「按标题搜 / 按 VN 编号搜」切换、自动按「含假名日文标题 → 原名 → 主标题」挑选默认关键词，并提供最多 8 个去重多语言候选标题（含拉丁转写）一键切换。
  - `SearchGal` 默认走应用内 WebView 自动触发回车检索，`TouchGal` 外部浏览器打开并自动复制关键词方便直接粘贴，其余站点均直接在系统浏览器打开搜索结果（`Bangumi` 使用路径段编码并限定游戏分类 `cat=4`）。
- **多引擎智能翻译（人工优先 + 持久缓存）**：支持作品简介、角色简介及用户评论翻译；作品简介优先匹配 `vndbtran` 社区人工汉化，未命中时按 **Google → Microsoft Edge → MyMemory** 多引擎自动降级（设置页可手动切换偏好引擎），翻译结果持久化缓存至本地磁盘并清晰标注来源。
- **原生投票分布、贝叶斯评分与游玩时长统计**：详情页内置 10–1 分圆角柱状投票分布图与原生「全部投票」（`/vn/:id/votes`）、「游玩时长统计」（`/vn/:id/lengthvotes`）页面；已登录用户可直接提交、修改或撤销打分与游玩时长（`lengthvote`），未登录用户也可在本地记录评分与游玩时长。
- **浏览历史**：自动记录最近浏览的 VN 作品（本地增量缓存），支持左滑单条删除与一键清空。

### 2. 以图搜作品与全能搜索
- **以图搜作品（AnimeTrace 默认模型）与本地识图历史**：
  - 搜索页右上角提供简洁识图图标入口，支持从相册选图（自动压缩至最长边 `1280px`、JPEG `85`）、预览图全屏缩放、失败原图一键重试与请求取消防竞态。
  - 客户端直连 AnimeTrace 公开识图接口且不硬编码模型名（始终使用服务端当前默认模型），完整映射限流与状态码提示（含 HTTP 429 / `17737`）；识别完成后自动分批并发反查 VNDB 作品卡片，未匹配项提供一键跳搜 VNDB 入口。
  - 识图页右上角内置 **「识图历史」**，每次识别自动本地保存图片与完整识别/匹配结果（最多 30 条），支持随时离线回看、重新识别、单条删除与一键清空。
- **7 类目标聚合搜索与高级筛选**：
  - 支持在 **VN 作品、角色、制作商、制作人员、发行版本、标签、特质** 间切换检索。
  - **VN 筛选**：语言、平台（含 PC-98/PC-88 等）、发行年份区间、最低贝叶斯评分、标签 ID/中文、开发商及 6 种排序方式。
  - **角色筛选**：角色定位、血型、性别、罩杯、身高/体重/三围/年龄区间、生日月份、特质 ID/中文、声优 ID、关联 VN ID 等。
- **多条件随机 VN**：支持按语言、平台、标签、最低评分、年份、R18、免费与游戏引擎组合抽取随机作品。

### 3. 轻量化好友关注系统（纯客户端 · VNDB API v2）
- **好友关注与动态中心（`/friends`）**：无需独立服务器，通过用户名、UID 或 VNDB 主页链接即可关注好友并设置本地备注；动态流汇总好友的开坑、通关、评分与短评，支持按状态与单个好友筛选。
- **原生好友主页（`/user/:id`）**：提供 **书单 / 近期 / 品味** 三个原生标签页，本地生成评分分布与口味契合度对比、共同作品评分对照及高分未玩种草推荐；作品详情页零额外请求展示关注好友评价。
- **本地好友 JSON 备份与恢复**：在「列表导入 / 导出」页面支持将好友列表（含本地备注）导出为 JSON 或一键恢复至新设备。

### 4. 角色、声优、制作方与高覆盖率本地化
- **角色详情页官方大类分组特质**：按 VNDB 官方大类（发型、眼睛、身体、服饰、性格、身份等）分组展示角色特质，大类名支持直达根特质页，并支持角色简介一键翻译。
- **日文名优先与内嵌制作方作品**：角色与声优详情页优先展示日文原名并支持长按复制；制作商详情页内嵌分页加载全部关联作品，支持关注制作商与新作红点提醒。
- **94%+ 标签与特征中文化**：完整保留原有社区人工译名优先，并合并开源词典 [`illusionlie/vndb-tags-cn`](https://github.com/illusionlie/vndb-tags-cn)（MIT License），覆盖 **2,851 / 3,020 个标签（94.4%）** 与 **3,154 / 3,338 个特征（94.5%）**，全局支持中文名、英文名或 `g`/`i` ID 检索。
- **多语言界面与标题偏好**：界面支持 **简体中文 / 英语 / 日语** 三语切换；作品标题支持 **罗马音优先 / 日文原名优先 / 中文优先**。

### 5. 首页、列表管理与 XML 导入导出
- **首页自定义布局与全量浏览**：支持自定义首页模块顺序与隐藏/恢复任意模块；支持 `/vns` 全量视觉小说多维排序浏览。
- **我的列表与 VNDB 标准 XML 备份**：
  - 实时统计各状态与自定义标签作品数，支持列表内搜索、6 维排序、原生日期选择器与原地局部刷新。
  - 完整兼容 VNDB 官方 `<vndb-export version="1.0">` 格式导入/导出；**游客模式**可在本地维护列表、打分、记录游玩时长并批量补全封面；**登录同步**支持合并/跳过/覆盖策略、本地 Diff 跳过无变动条目、防 429 分片限流与可中途取消。
- **精简显示、250% 封面缩放与平板多列网格**：
  - 支持独立隐藏列表/详情页语言与平台标签、原位置显示发售日期。
  - 支持自由缩放封面（`60%`–`250%`）及平板多列网格（`1 列 / 2 列 / 4 列`）。

### 6. 底层网络栈、120Hz 流畅度与个性化主题
- **原生网络引擎（`native_dio_adapter`）**：Android 接入 **Cronet**，iOS / macOS 接入 **NSURLSession**（自动兼容 HTTP/2、HTTP/3、Brotli 及系统代理/VPN，无 Play 服务设备无缝回退至长连接 Dart IO）；`VndbClient` 内置滑动窗口限流、并发去重与 `429` 冷却退避。
- **120Hz 渲染与后台 Isolate 解析**：重型 XML/HTML/缓存序列化全部通过 `Isolate.run` 移出主线程；毛玻璃与极光流光引入帧率节拍控制与离屏暂停，兼顾高帧流畅度与质感。
- **Google Material 3 Expressive 主题**：支持浅色/深色/跟随系统、动态极光流光、**0%–90% 区块玻璃透明度滑块**、20 种莫奈主题色、自定义本地背景图与头像，以及启动静默检查 GitHub 最新 Release。

---

## 🛠 技术栈

- **框架**：Flutter 3.x
- **状态管理**：Riverpod 2 (`flutter_riverpod`)
- **路由管理**：Go Router (`go_router`)
- **网络请求**：Dio (`dio`) + 原生网络适配 (`native_dio_adapter`)
- **图片缓存与矢量图**：`cached_network_image`、`flutter_svg`
- **本地与安全存储**：`shared_preferences`、`flutter_secure_storage`
- **数据解析与系统集成**：`xml`、`file_picker`、`share_plus`、`flutter_inappwebview`、`url_launcher`、`image_picker`、`path_provider`、`package_info_plus`

---

## 🚀 开始使用

### 环境要求

- Flutter SDK `>= 3.0.0 < 4.0.0`
- Android SDK / JDK 17（用于 Android 构建）
- VNDB 账号（用于个人列表同步、投票评分等需要鉴权的功能；本地列表、浏览、搜索、以图搜作品与跨站搜索均可免登录使用）

### 克隆与构建

```bash
# 克隆仓库
git clone https://github.com/nuclearmilk/VNora.git
cd VNora

# 安装依赖
flutter pub get

# 构建通用单包 Release APK（含全架构）
flutter build apk --release

# 或按 CPU 架构分包构建（体积更小）
flutter build apk --release --split-per-abi
```

### 开发运行

```bash
# 调试模式运行
flutter run

# 发布模式运行
flutter run --release
```

---

## 📂 项目结构

```text
lib/
├── core/                  # 核心基础层
│   ├── api/               # VNDB Kana API 客户端、原生 HTTP 适配器与各端点封装
│   ├── constants/         # 站点与通用常量配置
│   ├── i18n/              # 标签 (Tag) 与特征 (Trait) 中文术语词典
│   ├── l10n/              # 界面多语言本地化 (中/英/日)
│   ├── models/            # 数据模型定义（含 VNDB XML 导出模型）
│   ├── providers/         # Riverpod 全局与详情状态提供者
│   ├── router/            # Go Router 路由表配置
│   ├── services/          # 多引擎翻译、以图搜作品/历史、跨站搜索/注入、好友分析、XML 同步与更新检测
│   └── theme/             # Material 3 主题与背景壁纸配置
├── features/              # 业务功能模块
│   ├── about/             # 关于页面
│   ├── characters/        # 角色列表与详情页（含官方大类特质分组与简介翻译）
│   ├── follows/           # 关注的制作商管理
│   ├── friends/           # 好友关注、动态流与原生用户主页
│   ├── history/           # 本地浏览历史
│   ├── home/              # 首页
│   ├── lists/             # 用户收藏列表与 XML / 好友 JSON 导入导出页
│   ├── login/             # 登录与 Token 认证页
│   ├── notifications/     # 制作商新作消息中心
│   ├── producers/         # 制作商列表与内嵌作品详情页
│   ├── quotes/            # 名言展示
│   ├── random/            # 多条件随机 VN 抽取页
│   ├── releases/          # 发行版本详情页
│   ├── search/            # 聚合搜索、高级筛选与 AnimeTrace 以图搜作品页
│   ├── settings/          # 设置页面
│   ├── staff/             # 制作人员与声优列表/详情页
│   ├── tags/              # 标签列表与详情页
│   ├── traits/            # 角色特征列表与详情页
│   ├── users/             # 用户查询页
│   ├── vn_browse/         # 视觉小说全量浏览页
│   ├── vn_detail/         # 视觉小说详情、跨站搜索面板、投票分布、评论与列表编辑弹窗
│   └── webview/           # 应用内网页浏览（支持 SearchGal 自动提交注入）
├── widgets/               # 通用可复用 UI 组件
├── app.dart               # 根应用组件
└── main.dart              # 应用入口文件
```

---

## 🙏 致谢

- 早期基础架构致谢原开源项目：[sunxibing114514/VNclient](https://github.com/sunxibing114514/VNclient)
- 数据接口与文档由 [VNDB Kana API](https://api.vndb.org/kana) 提供
- 以图搜作品识别能力由 [AnimeTrace](https://ai.animedb.cn/) 公开接口提供
- 标签与特征中文补全词典来自 [illusionlie/vndb-tags-cn](https://github.com/illusionlie/vndb-tags-cn)（MIT License，整理自 GreasyFork [`#445990` VNDBTranslatorLib_](https://greasyfork.org/scripts/445990)）
- 人工汉化简介数据源来自 `vndbtran` 社区项目
- 部分早期背景图资源来自 [daniel-c-j/vndb-lite](https://github.com/daniel-c-j/vndb-lite)

## 📄 许可证

本项目基于 [Apache-2.0 License](./LICENSE) 开源。
