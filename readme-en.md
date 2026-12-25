# VNora

[中文](./README.md)

**VNora** is an independent third-party Flutter client for [VNDB](https://vndb.org/) (Visual Novel Database), crafted with Google Material 3 Expressive frosted glass & aurora visuals and comprehensive mobile enhancements.

> Evolution Note: VNora originally evolved from [sunxibing114514/VNclient](https://github.com/sunxibing114514/VNclient) and now operates as an independent project after extensive UI, architecture, and performance overhauls. Parts of this codebase were generated and refactored with AI assistance.

---

## 📱 UI Showcase & Demo

<p align="center">
  <img src="docs/showcase/vnora-demo.gif" alt="VNora Live Demo" width="280" />
</p>

| Daylight Monet · Home | Search & Gemini Glow | List & Sliding Capsule | Luminous Aurora · Dark | 0% Glass Borderless |
| :---: | :---: | :---: | :---: | :---: |
| <img src="docs/showcase/showcase-home-light.png" alt="Daylight Monet Home" width="180" /> | <img src="docs/showcase/showcase-search-glow.png" alt="Search with Gemini Glow" width="180" /> | <img src="docs/showcase/showcase-list-capsule.png" alt="User List with Sliding Capsule" width="180" /> | <img src="docs/showcase/showcase-settings-dark-aurora.png" alt="Dark Mode Luminous Aurora" width="180" /> | <img src="docs/showcase/showcase-settings-zero-opacity.png" alt="0% Opacity Borderless Cards" width="180" /> |

---

## ✨ Features

### 1. Visual Novel Details, Cross-Site Search & Native Stats
- **Comprehensive VN Information**: Developers, publishers, relations, tags (with category & spoiler level filters), lazy-loaded characters, collapsible staff credits by role, releases, screenshots, and external links, with native **VNDB BBCode** rendering.
- **Share Menu & 9-Site Cross-Site Search**:
  - Top-right share button opens a 2-action menu: **Copy VN Link** and **Search External Sites**.
  - Supports 9 external sites in fixed order (**鲲galgame, 失落小站, 一起萌, 稻荷, SearchGal, TouchGal, 2DFan, Moyu, Bangumi**), with title vs. VN ID mode toggle, Japanese-kana-first default keyword selection, and up to 8 deduplicated multilingual candidate title chips (including Latin transliterations).
  - `SearchGal` opens in the in-app WebView with automatic search submission; `TouchGal` opens in the system browser while copying the keyword to the clipboard; all other sites open directly in the system browser (`Bangumi` uses path-segment encoding with `cat=4` for games).
- **Multi-Engine Translation with Disk Cache**: Prioritizes community human translations (`vndbtran`) for VN descriptions and falls back cleanly through **Google → Microsoft Edge → MyMemory** (configurable in Settings), with persistent disk caching and clear source attribution. Also supports character bios and reviews.
- **Native Vote Distribution & Length Stats**: Interactive 10–1 vote histogram, native All Votes (`/vn/:id/votes`) and Playtime Length Stats (`/vn/:id/lengthvotes`) pages, direct voting, and local guest rating/playtime tracking.
- **Browsing History**: Automatically records recently viewed VNs locally with swipe-to-delete and one-tap clear.

### 2. Reverse Image Search & Unified Search
- **AnimeTrace Reverse Image Search + Local History**:
  - Accessible from the clean icon button in the top-right corner of the Search page. Picks gallery images (auto-resized to `1280px` max edge, JPEG `85`), supports fullscreen zoom, retry on existing image, and request cancellation.
  - Connects directly to AnimeTrace's public API using its active default model (no hardcoded model name), maps rate limits (`429` / `17737`), and automatically matches recognized titles against VNDB with fallback direct search.
  - Built-in **Image Search History** (up to 30 entries) persists both the image copy and full recognition/VNDB match cards locally for offline replay, re-recognition, single delete, or clear all.
- **7-Target Unified Search & Advanced Filters**: Search across **VNs, Characters, Producers, Staff, Releases, Tags, and Traits**, with rich filters for VNs and characters, plus configurable **Random VN** discovery.

### 3. Lightweight Friends System (Client-Only · VNDB API v2)
- **Friends & Activity Feed (`/friends`)**: Follow VNDB users by username, UID, or profile URL with local nicknames; browse recent play/rating/review activity, native user profiles (List / Recent / Taste compatibility), inline friend ratings on VN detail pages, and JSON backup/restore.

### 4. Character, Voice Actor, Producer & Localization Enhancements
- **Grouped Character Traits & Bio Translation**: Displays character traits grouped by official VNDB root categories with one-tap bio translation.
- **Japanese-First Names & Inline Producer Works**: Prioritizes Japanese names on character/staff pages with long-press copy, inline paginated works on producer detail pages, and producer follow alerts.
- **94%+ Tag & Trait Chinese Dictionary**: Covers **2,851 / 3,020 tags (94.4%)** and **3,154 / 3,338 traits (94.5%)** via [`illusionlie/vndb-tags-cn`](https://github.com/illusionlie/vndb-tags-cn) (MIT), searchable by Chinese, English, or `g`/`i` ID.
- **Multi-Language UI & Title Modes**: Supports **Simplified Chinese / English / Japanese** UI and **Romaji / Japanese / Chinese** title priority.

### 5. Home Layout, Lists & VNDB XML Backup
- **Customizable Home & Full VN Browser (`/vns`)**: Reorder or hide any home module and browse the full VNDB catalog with multi-dimensional sorting.
- **VNDB XML Import/Export & Guest Lists**: Supports standard `<vndb-export version="1.0">` import/export, offline guest lists, smart diff-based account sync with 429 protection, customizable cover scale (**60%–250%**), and tablet multi-column grids (`1 / 2 / 4` columns).

### 6. Native Networking, Performance & Material 3 Expressive Theming
- **Platform Native HTTP (`native_dio_adapter`)**: Uses **Cronet** on Android and **NSURLSession** on iOS/macOS (HTTP/2, HTTP/3/QUIC, Brotli, system proxy/VPN) with automatic Dart IO fallback, plus background `Isolate.run` parsing for 120Hz fluidity.
- **Material 3 Expressive UI**: Light/dark/system themes, ambient aurora glow, **0%–90% glass opacity slider**, 20 Monet accent palettes, custom local wallpapers/avatars, and silent GitHub Releases update checks.

---

## 🚀 Getting Started

### Prerequisites

- Flutter SDK `>= 3.0.0 < 4.0.0`
- Android SDK / JDK 17 (for Android builds)
- A VNDB account (optional — only needed for account list sync and voting; browsing, search, reverse image search, cross-site search, and guest lists work without sign-in)

### Installation & Build

```bash
# Clone the repository
git clone https://github.com/nuclearmilk/VNora.git
cd VNora

# Install dependencies
flutter pub get

# Build universal release APK
flutter build apk --release

# Or build split-per-ABI APKs
flutter build apk --release --split-per-abi
```

---

## 🙏 Acknowledgments

- Early architecture inspired by [sunxibing114514/VNclient](https://github.com/sunxibing114514/VNclient)
- Data powered by [VNDB Kana API](https://api.vndb.org/kana)
- Reverse image recognition powered by [AnimeTrace](https://ai.animedb.cn/)
- Chinese tag & trait dictionary from [illusionlie/vndb-tags-cn](https://github.com/illusionlie/vndb-tags-cn) (MIT License)
- Community Chinese descriptions from `vndbtran`

## 📄 License

Licensed under the [Apache-2.0 License](./LICENSE).
