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

### 1. 视觉小说（VN）详情与浏览
- **完整作品信息**：涵盖开发商（支持多厂商一键跳转）、发行商、关系作品、标签（支持内容/技术/色情分类与剧透等级过滤）、出场角色、制作人员（按剧本/美术/音乐/配音等职位折叠展示）、发行版本、截图预览与外部链接；简介支持 **VNDB BBCode 富文本渲染**（剧透点击展开、链接内嵌浏览、原生选中与长按复制）。
- **简介智能翻译（人工优先）**：点击简介区「翻译」按钮时，优先查询并展示 `vndbtran` 社区人工汉化简介；未命中时自动回退至 MyMemory 机器翻译，并在下方清晰标注翻译来源。
- **贝叶斯评分、直接投票与游玩时长录入**：展示官方贝叶斯评分、排名与投票分布；已登录用户可在详情页直接弹窗打分（实时显示「我的投票」当前分数，支持提交、修改与撤销投票），并支持通过网页会话录入/编辑官方游玩时长（`lengthvote`）；未登录用户也可在本地记录评分与游玩时长。
- **浏览历史**：自动记录最近浏览的 VN 作品（本地持久化），支持左滑单条删除与一键清空。

### 2. 角色、声优与制作方体验优化（Mod 定制增强）
- **角色与声优日文名优先**：
  - 角色详情页优先展示日文原名，英文/罗马音作为副标题，且日文名与英文名均支持长按复制。
  - 角色卡片与详情页中的配音声优仅优先显示日文名，避免多语言并列造成排版拥挤；点击声优可直接跳转至该声优的制作人员（Staff）详情页。
  - 声优/制作人员详情页以日文名为主标题、其他语言为副标题，其参与作品、歌曲与配音角色均按语言优先级展示。
- **制作方作品内嵌浏览**：在制作商（Producer）详情页直接内嵌分页加载该制作方的全部相关作品，无需跳转外部网页或搜索页。
- **制作商关注与新作提醒**：支持关注任意制作商，应用启动及下拉刷新时自动检测已关注制作商的新作，并在首页右上角消息中心红点提醒。

### 3. 标签 / 特征与界面本地化
- **高覆盖率标签与特征中文化（94%+）**：完整保留原有 400 条标签 + 400 条特征社区人工译名优先，并合并开源词典 [`illusionlie/vndb-tags-cn`](https://github.com/illusionlie/vndb-tags-cn)（MIT License），现已覆盖 **2,851 / 3,020 个标签（94.4%）** 与 **3,154 / 3,338 个特征（94.5%）**，在详情页徽章、列表及搜索结果中优先显示中文（支持中英双语对照）。
- **多语言界面与标题偏好**：界面支持 **简体中文 / 英语 / 日语** 三语切换；作品标题支持在设置中选择 **罗马音优先** 或 **日文/原名优先**。

### 4. 搜索与随机探索
- **全能多目标搜索**：支持在 **VN 作品、角色、制作商、制作人员、发行版本、标签、特质** 7 类目标间切换搜索。
- **VN 与角色高级筛选面板**：
  - **VN 筛选**：语言、平台（含 PC-98/PC-88 等）、发行年份区间、最低贝叶斯评分、标签 ID、开发商及 6 种排序方式。
  - **角色筛选**：角色定位、血型、性别、罩杯、身高/体重/三围/年龄区间、生日月份、特质 ID、声优 ID、关联 VN ID 等。
- **搜索框交互精简**：搜索框最左侧集成「高级筛选」展开/收起按钮，右侧清空按钮（`×`）仅在输入文字后动态显示。
- **多条件随机 VN**：支持按语言、平台、标签、最低评分、年份、R18、免费与游戏引擎组合抽取随机作品。

### 5. 首页与「我的列表」管理
- **首页高效布局**：顶部优先展示「站点与社区」九宫格导航及登录用户快捷菜单，下方依次呈现「最近更改、猜你喜欢（基于收藏/通关标签智能推荐）、今日生日角色、刚刚发售、即将发售、数据库统计」与底部随机名言。
- **我的列表数量统计**：列表页顶部栏（包括「全部」、游玩中/已完成/搁置/弃坑/愿望单等预设状态及自定义标签分组）均实时统计并显示对应的 VN 作品数量，并支持列表内搜索与高级筛选。
- **规范化日期选择器与卡片局部刷新**：编辑列表条目的「开始日期」与「完成日期」采用原生日期选择器（统一保存为 `YYYY-MM-DD`，支持一键清除），长按编辑后原地刷新保留滚动位置。
- **VNDB 标准 XML 导入 / 导出与游客本地模式**：
  - 兼容 VNDB 官方导出格式 `<vndb-export version="1.0">`，支持解析/导出作品列表、标签、小数评分、起止日期、备注、发售版本（`rlist`）、游玩时长（`length-votes`）及评测节点保留。
  - **游客 / 未登录用户**可直接将游戏保存到本地（`guest_ulist.json`）、打分、记录游玩时长，并通过公开 `POST /vn` 批量补全封面与资料；导出时支持独立脱敏开关（是否包含 `<user>`、私密条目、备注、游玩时长与评测）。
  - **已登录账号同步**提供「合并 / 跳过已有 / 覆盖」策略、自动过滤虚拟标签 `0`/`7` 与缺失自定义标签、请求间隔与 429 退避重试、可中途停止与进度明细，并支持按需开启网页会话游玩时长同步（默认关闭并附备份风险提示）。
- **精简显示与封面图缩放设置**（「设置 → 交互与列表」）：
  - 支持独立开关 **「隐藏列表语言与平台」**（默认开启，影响列表、搜索、历史等非详情页，保留列表状态图标）与 **「隐藏详情页语言与平台」**（默认开启）。
  - 开启隐藏列表语言与平台后，会出现 **「原位置显示发售日期」** 子开关，可在状态星标/勾选图标后以搜索页同款日历样式显示发售日期。
  - 新增 **「自定义封面图大小」** 开关（默认关闭），开启后通过滑动条自由缩放（`60%`–`180%`）列表、搜索及历史页封面并同步调整解码尺寸，关闭后自动恢复默认 `100%`。

### 6. 个性化主题与版本更新
- **Google Material 3 Expressive（晴空莫奈 / 极光光晕）**：默认浅色磨砂主题，支持深色/浅色/跟随系统模式、动态弥散流光、**0%–90% 区块透明度滑块**、高纯度粉色等 20 种莫奈主题色，以及从相册选取**自定义背景图与本地头像**。
- **无背景清爽顶栏按钮**：首页（消息/随机/设置）、列表页（导入/导出）、「我的」页（设置）与详情页（返回/分享/搜索）顶栏图标统一采用无独立底色的标准 `IconButton`。
- **动态版本管理与启动静默自动检查更新**：应用版本号自动从安装包元数据（`package_info_plus`）读取；启动后在后台静默检查 GitHub 最新 Release（设置页提供「自动检查新版本」开关，默认开启），发现新版本时弹窗提供 **「仅本次关闭」「7天内不提醒」「永不提醒」** 及 **「前往下载」**。

---

## 🛠 技术栈

- **框架**：Flutter 3.x
- **状态管理**：Riverpod 2 (`flutter_riverpod`)
- **路由管理**：Go Router (`go_router`)
- **网络请求**：Dio (`dio`)
- **图片缓存与矢量图**：`cached_network_image`、`flutter_svg`
- **本地与安全存储**：`shared_preferences`、`flutter_secure_storage`
- **数据解析与系统集成**：`xml`、`file_picker`、`share_plus`、`flutter_inappwebview`、`url_launcher`、`image_picker`、`path_provider`、`package_info_plus`

---

## 🚀 开始使用

### 环境要求

- Flutter SDK `>= 3.0.0 < 4.0.0`
- Android SDK / JDK 17（用于 Android 构建）
- VNDB 账号（用于个人列表管理、投票评分等需要鉴权的功能）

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
│   ├── api/               # VNDB Kana API 客户端与各端点封装
│   ├── constants/         # 站点与通用常量配置
│   ├── i18n/              # 标签 (Tag) 与特征 (Trait) 中文术语词典
│   ├── l10n/              # 界面多语言本地化 (中/英/日)
│   ├── models/            # 数据模型定义（含 VNDB XML 导出模型）
│   ├── providers/         # Riverpod 全局与详情状态提供者
│   ├── router/            # Go Router 路由表配置
│   ├── services/          # 翻译服务、更新检测、本地列表、XML 导入/导出与网页时长同步
│   └── theme/             # Material 3 主题与背景壁纸配置
├── features/              # 业务功能模块
│   ├── about/             # 关于页面
│   ├── characters/        # 角色列表与详情页
│   ├── follows/           # 关注的制作商管理
│   ├── history/           # 本地浏览历史
│   ├── home/              # 首页
│   ├── lists/             # 用户收藏列表与 XML 导入/导出页
│   ├── login/             # 登录与 Token 认证页
│   ├── notifications/     # 制作商新作消息中心
│   ├── producers/         # 制作商列表与内嵌作品详情页
│   ├── quotes/            # 名言展示
│   ├── random/            # 多条件随机 VN 抽取页
│   ├── releases/          # 发行版本详情页
│   ├── search/            # 多目标聚合搜索与高级筛选页
│   ├── settings/          # 设置页面
│   ├── staff/             # 制作人员与声优列表/详情页
│   ├── tags/              # 标签列表与详情页
│   ├── traits/            # 角色特征列表与详情页
│   ├── users/             # 用户查询页
│   ├── vn_detail/         # 视觉小说详情、列表编辑弹窗与投票弹窗
│   └── webview/           # 应用内网页浏览
├── widgets/               # 通用可复用 UI 组件
├── app.dart               # 根应用组件
└── main.dart              # 应用入口文件
```

---

## 🙏 致谢

- 早期基础架构致谢原开源项目：[sunxibing114514/VNclient](https://github.com/sunxibing114514/VNclient)
- 数据接口与文档由 [VNDB Kana API](https://api.vndb.org/kana) 提供
- 标签与特征中文补全词典来自 [illusionlie/vndb-tags-cn](https://github.com/illusionlie/vndb-tags-cn)（MIT License，整理自 GreasyFork [`#445990` VNDBTranslatorLib_](https://greasyfork.org/scripts/445990)）
- 人工汉化简介数据源来自 `vndbtran` 社区项目
- 部分早期背景图资源来自 [daniel-c-j/vndb-lite](https://github.com/daniel-c-j/vndb-lite)

## 📄 许可证

本项目基于 [Apache-2.0 License](./LICENSE) 开源。
