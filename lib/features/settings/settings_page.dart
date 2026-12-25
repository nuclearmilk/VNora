import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/list_entry.dart';
import '../../core/providers/auth_provider.dart';
import '../../core/providers/detail_providers.dart';
import '../../core/providers/locale_provider.dart';
import '../../core/providers/theme_provider.dart';
import '../../core/services/update_checker.dart';
import '../../core/theme/app_backgrounds.dart';
import '../../widgets/avatar_picker_sheet.dart';
import '../../widgets/glass_surface.dart';
import '../../widgets/section_header.dart';
import '../../widgets/update_dialog.dart';

/// Settings page: token management, appearance, language, WebView login, links.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  static const _storage = FlutterSecureStorage();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  bool _checkingUpdate = false;
  UpdateResult? _updateResult;
  double? _coverScalePreview;

  @override
  void initState() {
    super.initState();
    _loadCredentials();
  }

  @override
  void dispose() {
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  Future<void> _loadCredentials() async {
    final user = await _storage.read(key: 'vndb_web_user') ?? '';
    final pass = await _storage.read(key: 'vndb_web_pass') ?? '';
    if (!mounted) return;
    _userController.text = user;
    _passController.text = pass;
  }

  Future<void> _saveCredentials() async {
    await _storage.write(key: 'vndb_web_user', value: _userController.text);
    await _storage.write(key: 'vndb_web_pass', value: _passController.text);
    if (mounted) {
      final l10n = ref.read(l10nProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.tr('savedCredentials'))),
      );
    }
  }

  Future<void> _checkForUpdates() async {
    setState(() {
      _checkingUpdate = true;
      _updateResult = null;
    });
    final result = await ref.read(updateCheckerProvider).check();
    if (mounted) {
      setState(() {
        _checkingUpdate = false;
        _updateResult = result;
      });
      if (result.isError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.error!)),
        );
      } else if (result.hasUpdate) {
        _showUpdateDialog(result);
      } else if (!result.isError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已是最新版本 (v${result.currentVersion})')),
        );
      }
    }
  }

  void _showUpdateDialog(UpdateResult result) {
    showUpdateAvailableDialog(context, result, isAutoPrompt: false);
  }

  String _formatSnoozeDate(int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authNotifierProvider);
    final l10n = ref.watch(l10nProvider);
    final theme = ref.watch(themeNotifierProvider);
    final locale = ref.watch(localeNotifierProvider);
    final appVersion = ref.watch(appVersionProvider);
    final autoUpdate = ref.watch(autoUpdatePrefsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.tr('settings'))),
      body: SingleChildScrollView(
        padding: EdgeInsets.only(
          top: 4,
          bottom: MediaQuery.paddingOf(context).bottom + 32,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          _SectionTitle(l10n.tr('account'), icon: Icons.manage_accounts_outlined),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ListTile(
                leading: const Icon(Icons.home_work_outlined),
                title: const Text('默认打开页面'),
                trailing: DropdownButton<StartupPage>(
                  value: theme.startupPage,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(value: StartupPage.home, child: Text('首页')),
                    DropdownMenuItem(value: StartupPage.search, child: Text('搜索')),
                    DropdownMenuItem(value: StartupPage.list, child: Text('列表')),
                    DropdownMenuItem(value: StartupPage.profile, child: Text('我的')),
                  ],
                  onChanged: (p) {
                    if (p != null) {
                      ref.read(themeNotifierProvider.notifier).setStartupPage(p);
                    }
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Icons.vpn_key_outlined),
                title: Text(l10n.tr('apiToken')),
                subtitle: Text(auth.isAuthenticated
                    ? '${l10n.tr("loggedIn")}: ${auth.user?.username} (${auth.user?.id})'
                    : l10n.tr('notLoggedIn')),
                trailing: auth.isAuthenticated
                    ? TextButton(
                        onPressed: () async {
                          await ref
                              .read(authNotifierProvider.notifier)
                              .logout();
                          if (context.mounted) context.go('/home');
                        },
                        child: Text(l10n.tr('logout')),
                      )
                    : TextButton(
                        onPressed: () => context.push('/login'),
                        child: Text(l10n.tr('signIn')),
                      ),
              ),
              ListTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: const Text('本地头像'),
                subtitle: Text(
                  theme.customAvatarPath != null &&
                          theme.customAvatarPath!.isNotEmpty
                      ? '已设置自定义头像'
                      : '使用默认文字头像',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showAvatarOptionsSheet(context, ref),
              ),
              SwitchListTile(
                secondary: Icon(
                  theme.showAvatar
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                title: const Text('在「我的」页面显示头像'),
                subtitle: const Text(
                  '关闭后「我的」页面不显示头像圆圈',
                  style: TextStyle(fontSize: 11),
                ),
                value: theme.showAvatar,
                onChanged: (v) =>
                    ref.read(themeNotifierProvider.notifier).setShowAvatar(v),
              ),
            ],
          ),
          _SectionTitle(l10n.tr('appearance'), icon: Icons.palette_outlined),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: Text(l10n.tr('seedColor')),
                subtitle: theme.useCustomSeedColor
                    ? const Text('自定义莫奈主题色', style: TextStyle(fontSize: 11))
                    : theme.backgroundId != 'none'
                        ? const Text('跟随背景主题', style: TextStyle(fontSize: 11))
                        : null,
                trailing: _ColorIndicator(
                  color: theme.effectiveSeedColor,
                  onTap: () => _pickColor(context, theme.effectiveSeedColor),
                ),
                onTap: () => _pickColor(context, theme.effectiveSeedColor),
              ),
              ListTile(
                leading: const Icon(Icons.brightness_6_outlined),
                title: Text(l10n.tr('themeMode')),
                subtitle: Text(
                  theme.mode == ThemeMode.light
                      ? '晴空莫奈（浅色磨砂）'
                      : theme.mode == ThemeMode.dark
                          ? '极光光晕（深色流光）'
                          : '跟随系统深浅切换',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: DropdownButton<ThemeMode>(
                  value: theme.mode,
                  underline: const SizedBox(),
                  items: [
                    DropdownMenuItem(
                      value: ThemeMode.dark,
                      child: Text(l10n.tr('dark')),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.light,
                      child: Text(l10n.tr('light')),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.system,
                      child: Text(l10n.tr('system')),
                    ),
                  ],
                  onChanged: (m) {
                    if (m != null) {
                      ref.read(themeNotifierProvider.notifier).setMode(m);
                    }
                  },
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.auto_awesome_outlined),
                title: const Text('弥散光与背景流光'),
                subtitle: const Text(
                  '在磨砂玻璃卡片底层呈现动态弥散光晕',
                  style: TextStyle(fontSize: 11),
                ),
                value: theme.auroraFlow,
                onChanged: (v) =>
                    ref.read(themeNotifierProvider.notifier).setAuroraFlow(v),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.opacity_rounded,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 16),
                        const Expanded(
                          child: Text(
                            '区块背景透明度',
                            style: TextStyle(fontSize: 16),
                          ),
                        ),
                        Text(
                          '${(theme.glassOpacity * 100).round()}%',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: theme.glassOpacity.clamp(0.0, 0.90),
                      min: 0.0,
                      max: 0.90,
                      divisions: 90,
                      label: '${(theme.glassOpacity * 100).round()}%',
                      onChanged: (v) => ref
                          .read(themeNotifierProvider.notifier)
                          .setGlassOpacity(v, persist: false),
                      onChangeEnd: (v) => ref
                          .read(themeNotifierProvider.notifier)
                          .setGlassOpacity(v, persist: true),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.wallpaper_outlined),
                title: const Text('背景主题'),
                subtitle: Text(theme.background.displayName),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _pickBackground(context, theme.backgroundId),
              ),
              ListTile(
                leading: const Icon(Icons.reorder_rounded),
                title: const Text('首页模块排序'),
                subtitle: const Text(
                  '自定义首页各区块的显示顺序',
                  style: TextStyle(fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const _HomeLayoutOrderPage(),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.title_rounded),
                title: const Text('作品名显示'),
                subtitle: Text(theme.titleDisplay == TitleDisplayMode.chinese
                    ? '优先中文'
                    : theme.titleDisplay == TitleDisplayMode.japanese
                        ? '日文/原名'
                        : '罗马音'),
                trailing: DropdownButton<TitleDisplayMode>(
                  value: theme.titleDisplay,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(
                      value: TitleDisplayMode.romanized,
                      child: Text('罗马音'),
                    ),
                    DropdownMenuItem(
                      value: TitleDisplayMode.japanese,
                      child: Text('日文/原名'),
                    ),
                    DropdownMenuItem(
                      value: TitleDisplayMode.chinese,
                      child: Text('优先中文'),
                    ),
                  ],
                  onChanged: (m) {
                    if (m != null) {
                      ref.read(themeNotifierProvider.notifier).setTitleDisplay(m);
                    }
                  },
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.blur_on_rounded),
                title: const Text('模糊色情图片'),
                subtitle: const Text('默认对色情/暴力图片进行模糊处理'),
                value: theme.blurNsfw,
                onChanged: (v) =>
                    ref.read(themeNotifierProvider.notifier).setBlurNsfw(v),
              ),
            ],
          ),
          const _SectionTitle('交互与列表', icon: Icons.tune_rounded),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ListTile(
                leading: const Icon(Icons.swipe_rounded),
                title: const Text('页面左右滑动切换'),
                subtitle: Text(
                  theme.horizontalSwipeMode == HorizontalSwipeMode.mainPages
                      ? '直接切换「首页 / 搜索 / 列表 / 我的」'
                      : '优先切换页内列表（如 全部 / 在玩 / 已完成）',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: DropdownButton<HorizontalSwipeMode>(
                  value: theme.horizontalSwipeMode,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(
                      value: HorizontalSwipeMode.innerTabs,
                      child: Text('页内列表'),
                    ),
                    DropdownMenuItem(
                      value: HorizontalSwipeMode.mainPages,
                      child: Text('底部主页面'),
                    ),
                  ],
                  onChanged: (m) {
                    if (m != null) {
                      ref
                          .read(themeNotifierProvider.notifier)
                          .setHorizontalSwipeMode(m);
                    }
                  },
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.vertical_align_top_rounded),
                title: const Text('下滑自动收起搜索与分类栏'),
                subtitle: const Text(
                  '在搜索页和列表页向下滑动时自动收入顶栏',
                  style: TextStyle(fontSize: 11),
                ),
                value: theme.autoCollapseTopBar,
                onChanged: (v) => ref
                    .read(themeNotifierProvider.notifier)
                    .setAutoCollapseTopBar(v),
              ),
              ListTile(
                leading: const Icon(Icons.view_week_outlined),
                title: const Text('列表标签排序'),
                subtitle: const Text(
                  '自定义「全部 / 在玩 / 已完成 / 愿望单」等显示顺序',
                  style: TextStyle(fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const _ListTabOrderPage(),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.event_outlined),
                title: const Text('列表卡片日期显示'),
                subtitle: Text(
                  switch (theme.listDateDisplay) {
                    ListDateDisplay.playDates => '显示开始 / 完成游玩日期',
                    ListDateDisplay.releaseDate => '显示游戏发售日期',
                    ListDateDisplay.none => '不在列表卡片显示日期',
                  },
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: DropdownButton<ListDateDisplay>(
                  value: theme.listDateDisplay,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(
                      value: ListDateDisplay.playDates,
                      child: Text('游玩日期'),
                    ),
                    DropdownMenuItem(
                      value: ListDateDisplay.releaseDate,
                      child: Text('发售日期'),
                    ),
                    DropdownMenuItem(
                      value: ListDateDisplay.none,
                      child: Text('无'),
                    ),
                  ],
                  onChanged: (mode) {
                    if (mode != null) {
                      ref
                          .read(themeNotifierProvider.notifier)
                          .setListDateDisplay(mode);
                    }
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Icons.sort_rounded),
                title: const Text('列表内默认排序'),
                subtitle: Text(
                  _sortFieldDescription(
                    theme.listSortField,
                    theme.listSortReverse,
                  ),
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: DropdownButton<String>(
                  value: _sortFieldValues.contains(theme.listSortField)
                      ? theme.listSortField
                      : 'vote',
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(value: 'vote', child: Text('我的投票分数')),
                    DropdownMenuItem(value: 'finished', child: Text('游玩结束时间')),
                    DropdownMenuItem(value: 'rating', child: Text('VNDB 平均分')),
                    DropdownMenuItem(value: 'started', child: Text('开始游玩时间')),
                    DropdownMenuItem(value: 'added', child: Text('添加时间')),
                    DropdownMenuItem(value: 'lastmod', child: Text('修改时间')),
                    DropdownMenuItem(value: 'released', child: Text('发行日期')),
                    DropdownMenuItem(value: 'votecount', child: Text('投票人数')),
                    DropdownMenuItem(value: 'title', child: Text('作品标题')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      ref.read(themeNotifierProvider.notifier).setListSort(v);
                    }
                  },
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.swap_vert_rounded),
                title: Text(_directionSwitchTitle(theme.listSortField)),
                subtitle: Text(
                  _directionSwitchSubtitle(
                    theme.listSortField,
                    theme.listSortReverse,
                  ),
                  style: const TextStyle(fontSize: 11),
                ),
                value: theme.listSortReverse,
                onChanged: (v) => ref
                    .read(themeNotifierProvider.notifier)
                    .setListSortDirection(theme.listSortField, v),
              ),
              ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: const Text('分别设置各排序方向'),
                subtitle: Text(
                  '投票:${theme.isListSortReverse('vote') ? '高→低' : '低→高'} · '
                  '结束:${theme.isListSortReverse('finished') ? '新→旧' : '旧→新'} · '
                  '均分:${theme.isListSortReverse('rating') ? '高→低' : '低→高'}',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _pickListSortDirections(context),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.visibility_off_outlined),
                title: const Text('隐藏列表语言与平台'),
                subtitle: const Text('在列表、搜索、历史等非详情页隐藏语言国旗与平台图标'),
                value: theme.hideListLangPlat,
                onChanged: (v) => ref
                    .read(themeNotifierProvider.notifier)
                    .setHideListLangPlat(v),
              ),
              if (theme.hideListLangPlat)
                SwitchListTile(
                  contentPadding: const EdgeInsets.only(left: 56, right: 16),
                  secondary: const Icon(Icons.calendar_today_outlined, size: 20),
                  title: const Text('原位置显示发售日期'),
                  subtitle: const Text('在列表状态图标（如星标/完成）后显示游戏发售日期'),
                  value: theme.showListReleaseDateAfterIcons,
                  onChanged: (v) => ref
                      .read(themeNotifierProvider.notifier)
                      .setShowListReleaseDateAfterIcons(v),
                ),
              SwitchListTile(
                secondary: const Icon(Icons.layers_clear_outlined),
                title: const Text('隐藏详情页语言与平台'),
                subtitle: const Text('在游戏详情页隐藏「平台」与「语言」信息行'),
                value: theme.hideDetailLangPlat,
                onChanged: (v) => ref
                    .read(themeNotifierProvider.notifier)
                    .setHideDetailLangPlat(v),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.rate_review_outlined),
                title: const Text('显示详情页评论板块'),
                subtitle: const Text('在视觉小说详情页「人员」栏后显示 VNDB 用户评测（默认关闭）'),
                value: theme.showDetailReviewsTab,
                onChanged: (v) => ref
                    .read(themeNotifierProvider.notifier)
                    .setShowDetailReviewsTab(v),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.photo_size_select_large_rounded),
                title: const Text('自定义封面图大小'),
                subtitle: Text(
                  theme.enableCustomCoverSize
                      ? '当前缩放 ${(theme.coverSizeScale * 100).round()}%（关闭后自动恢复默认）'
                      : '默认关闭，开启后可通过滑动条放大或缩小封面图',
                ),
                value: theme.enableCustomCoverSize,
                onChanged: (v) => ref
                    .read(themeNotifierProvider.notifier)
                    .setEnableCustomCoverSize(v),
              ),
              if (theme.enableCustomCoverSize)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '封面大小：${((_coverScalePreview ?? theme.coverSizeScale) * 100).round()}%',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () {
                              setState(() => _coverScalePreview = null);
                              ref
                                  .read(themeNotifierProvider.notifier)
                                  .setCoverSizeScale(1.0);
                            },
                            child: const Text('恢复默认'),
                          ),
                        ],
                      ),
                      Slider(
                        value: (_coverScalePreview ?? theme.coverSizeScale)
                            .clamp(0.6, 2.5),
                        min: 0.6,
                        max: 2.5,
                        divisions: 38,
                        label:
                            '${((_coverScalePreview ?? theme.coverSizeScale) * 100).round()}%',
                        onChanged: (v) =>
                            setState(() => _coverScalePreview = v),
                        onChangeEnd: (v) {
                          setState(() => _coverScalePreview = null);
                          ref
                              .read(themeNotifierProvider.notifier)
                              .setCoverSizeScale(v, persist: true);
                        },
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('60%',
                              style: Theme.of(context).textTheme.bodySmall),
                          Text('默认 100%',
                              style: Theme.of(context).textTheme.bodySmall),
                          Text('250%',
                              style: Theme.of(context).textTheme.bodySmall),
                        ],
                      ),
                    ],
                  ),
                ),
              SwitchListTile(
                secondary: const Icon(Icons.tablet_mac_rounded),
                title: const Text('平板模式'),
                subtitle: const Text('开启后可调整所有视觉小说卡片页面的排列列数'),
                value: theme.tabletMode,
                onChanged: (v) =>
                    ref.read(themeNotifierProvider.notifier).setTabletMode(v),
              ),
              Opacity(
                opacity: theme.tabletMode ? 1.0 : 0.45,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '视觉小说卡片列数${theme.tabletMode ? '' : '（需先开启平板模式）'}',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(value: 1, label: Text('1 列')),
                            ButtonSegment(value: 2, label: Text('2 列')),
                            ButtonSegment(value: 4, label: Text('4 列')),
                          ],
                          selected: {theme.vnCardColumns},
                          onSelectionChanged: theme.tabletMode
                              ? (set) => ref
                                  .read(themeNotifierProvider.notifier)
                                  .setVnCardColumns(set.first)
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          _SectionTitle(l10n.tr('language'), icon: Icons.language_outlined),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ListTile(
                leading: const Icon(Icons.language_rounded),
                title: Text(l10n.tr('language')),
                trailing: DropdownButton<Locale>(
                  value: locale,
                  underline: const SizedBox(),
                  items: [
                    DropdownMenuItem(
                      value: const Locale('zh'),
                      child: Text(l10n.tr('chinese')),
                    ),
                    DropdownMenuItem(
                      value: const Locale('en'),
                      child: Text(l10n.tr('english')),
                    ),
                    DropdownMenuItem(
                      value: const Locale('ja'),
                      child: Text(l10n.tr('japanese')),
                    ),
                  ],
                  onChanged: (l) {
                    if (l != null) {
                      ref.read(localeNotifierProvider.notifier).setLocale(l);
                    }
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Icons.translate_rounded),
                title: const Text('机翻引擎'),
                subtitle: Text(
                  theme.translationEngine.description,
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      theme.translationEngine.shortLabel,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                onTap: () => _pickTranslationEngine(
                  context,
                  theme.translationEngine,
                ),
              ),
            ],
          ),
          _SectionTitle(l10n.tr('webViewLogin'), icon: Icons.public_outlined),
          GlassCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.tr('webViewLoginDesc'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _userController,
                  decoration: InputDecoration(
                    labelText: l10n.tr('username'),
                    prefixIcon: const Icon(Icons.person_outline_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _passController,
                  decoration: InputDecoration(
                    labelText: l10n.tr('password'),
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                  ),
                  obscureText: true,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: Text(l10n.tr('saveCredentials')),
                      onPressed: _saveCredentials,
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                      label: Text(l10n.tr('openWebLogin')),
                      onPressed: () => context.push(
                          '/webview?url=${Uri.encodeComponent("https://vndb.org/u/login")}&title=${Uri.encodeComponent(l10n.tr("signIn"))}'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const _SectionTitle('数据与备份', icon: Icons.import_export_rounded),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ListTile(
                leading: const Icon(Icons.import_export_rounded),
                title: const Text('列表导入 / 导出 (VNDB XML)'),
                subtitle: const Text('支持访客本地列表与账号同步（测试版）'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/list-backup'),
              ),
            ],
          ),
          _SectionTitle(l10n.tr('about'), icon: Icons.info_outline_rounded),
          GlassGroupCard(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('当前版本'),
                subtitle: appVersion.when(
                  data: (version) => Text('v$version'),
                  loading: () => const Text('读取中…'),
                  error: (_, __) => const Text('未知'),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.update_rounded),
                title: const Text('自动检查新版本'),
                subtitle: Text(
                  !autoUpdate.enabled
                      ? '已关闭'
                      : autoUpdate.isSnoozed()
                          ? '已暂停提醒至 ${_formatSnoozeDate(autoUpdate.snoozeUntilMs!)}'
                          : '启动时在后台静默检查更新',
                ),
                value: autoUpdate.enabled,
                onChanged: (v) =>
                    ref.read(autoUpdatePrefsProvider.notifier).setEnabled(v),
              ),
              ListTile(
                leading: _checkingUpdate
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: Padding(
                          padding: EdgeInsets.all(2),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : const Icon(Icons.system_update_outlined),
                title: const Text('检查更新'),
                subtitle: _updateResult == null || _updateResult!.isError
                    ? null
                    : _updateResult!.hasUpdate
                        ? Text(
                            '新版本可用: v${_updateResult!.latestVersion}',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          )
                        : Text('已是最新版本 (v${_updateResult!.currentVersion})'),
                trailing:
                    _checkingUpdate ? null : const Icon(Icons.chevron_right_rounded),
                onTap: _checkingUpdate ? null : _checkForUpdates,
              ),
              ListTile(
                leading: const Icon(Icons.info_rounded),
                title: Text(l10n.tr('aboutClient')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/about'),
              ),
              ListTile(
                leading: const Icon(Icons.code_rounded),
                title: const Text('GitHub'),
                subtitle: const Text('nuclearmilk/VNora'),
                trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                onTap: () => launchUrl(Uri.parse(AppLinks.github),
                    mode: LaunchMode.externalApplication),
              ),
              ListTile(
                leading: const Icon(Icons.book_outlined),
                title: Text(l10n.tr('apiDocs')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push(
                    '/webview?url=${Uri.encodeComponent(AppLinks.apiDocs)}&title=${Uri.encodeComponent(l10n.tr("apiDocs"))}'),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }

  Future<void> _pickTranslationEngine(
    BuildContext context,
    TranslationEngine current,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final scheme = Theme.of(sheetCtx).colorScheme;
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  child: Text(
                    '选择机翻引擎',
                    style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                for (final engine in TranslationEngine.values) ...[
                  _translationEngineOption(
                    context: sheetCtx,
                    engine: engine,
                    selected: engine == current,
                    onTap: () {
                      ref
                          .read(themeNotifierProvider.notifier)
                          .setTranslationEngine(engine);
                      Navigator.pop(sheetCtx);
                    },
                  ),
                  if (engine != TranslationEngine.values.last)
                    const SizedBox(height: 6),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _translationEngineOption({
    required BuildContext context,
    required TranslationEngine engine,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (engine) {
      TranslationEngine.auto => Icons.auto_awesome_rounded,
      TranslationEngine.google => Icons.g_translate_rounded,
      TranslationEngine.microsoft => Icons.public_rounded,
      TranslationEngine.mymemory => Icons.hub_outlined,
    };
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.12)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: selected
            ? BorderSide(color: scheme.primary.withValues(alpha: 0.35))
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: Icon(
          icon,
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
        ),
        title: Text(
          engine.label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurface,
          ),
        ),
        subtitle: Text(
          engine.description,
          style: TextStyle(
            fontSize: 11,
            color: scheme.onSurfaceVariant,
          ),
        ),
        trailing: selected
            ? Icon(Icons.check_rounded, color: scheme.primary, size: 20)
            : null,
        onTap: onTap,
      ),
    );
  }

  Future<void> _pickColor(BuildContext context, Color current) async {
    final l10n = ref.read(l10nProvider);
    final presets = <Color>[
      const Color(0xFFFF85B3), // Sakura Pink
      const Color(0xFFFF5C9E), // Sweet Pink
      const Color(0xFFFF2E7E), // Berry Rose Pink
      const Color(0xFFF472B6), // Pastel Pink
      const Color(0xFFEC4899), // Vivid Pink
      const Color(0xFFFB7185), // Coral Pink
      const Color(0xFFEF4444), // Crimson Red
      const Color(0xFFF97316), // Tangerine Orange
      const Color(0xFFF59E0B), // VNDB Amber
      const Color(0xFFEAB308), // Sunny Yellow
      const Color(0xFF84CC16), // Lime Green
      const Color(0xFF10B981), // Emerald Mint
      const Color(0xFF2DD4BF), // Aqua Mint
      const Color(0xFF14B8A6), // Teal
      const Color(0xFF06B6D4), // Cyan
      const Color(0xFF38BDF8), // Sky Blue
      const Color(0xFF3B82F6), // Cobalt Blue
      const Color(0xFF6366F1), // Indigo
      const Color(0xFF8B5CF6), // Violet
      const Color(0xFFA855F7), // Lavender Purple
    ];

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        Color selected = current;
        return StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            title: Text(l10n.tr('seedColor')),
            content: SizedBox(
              width: 280,
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: presets
                    .map((c) => GestureDetector(
                          onTap: () => setState(() => selected = c),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: selected.toARGB32() == c.toARGB32()
                                  ? Border.all(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurface,
                                      width: 3,
                                    )
                                  : null,
                            ),
                          ),
                        ))
                    .toList(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l10n.tr('cancel')),
              ),
              FilledButton(
                onPressed: () {
                  ref
                      .read(themeNotifierProvider.notifier)
                      .setSeedColor(selected);
                  Navigator.pop(ctx);
                },
                child: Text(l10n.tr('save')),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickBackground(BuildContext context, String currentId) async {
    final l10n = ref.read(l10nProvider);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        String selected = currentId;
        return StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            title: const Text('选择背景主题'),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            content: SizedBox(
              width: 320,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final bg in AppBackgrounds.all)
                    _backgroundTile(
                      context: ctx,
                      bg: bg,
                      selected: selected,
                      onTap: () => setState(() => selected = bg.id),
                    ),
                  // Custom image option (dynamic, shows preview if active).
                  _backgroundTile(
                    context: ctx,
                    bg: AppBackgrounds.custom(
                      ref.read(themeNotifierProvider).customBackgroundPath ??
                          '',
                    ),
                    selected: selected,
                    onTap: () async {
                      Navigator.pop(ctx);
                      await _pickCustomImage();
                    },
                    isCustom: true,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l10n.tr('cancel')),
              ),
              FilledButton(
                onPressed: () {
                  ref
                      .read(themeNotifierProvider.notifier)
                      .setBackground(selected);
                  Navigator.pop(ctx);
                },
                child: Text(l10n.tr('save')),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Builds a single selectable background tile.
  Widget _backgroundTile({
    required BuildContext context,
    required AppBackground bg,
    required String selected,
    required VoidCallback onTap,
    bool isCustom = false,
  }) {
    final isSelected = bg.id == selected;
    Widget? leading;
    if (isCustom) {
      final path = ref.read(themeNotifierProvider).customBackgroundPath;
      final fallback = Container(
        color: bg.seedColor,
        child: const Icon(Icons.add_photo_alternate,
            color: Colors.white, size: 20),
      );
      leading = ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 40,
          height: 40,
          child: (path != null && path.isNotEmpty)
              ? Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => fallback,
                )
              : fallback,
        ),
      );
    } else {
      leading = ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 40,
          height: 40,
          child: bg.asset.isEmpty
              ? Container(
                  color: bg.seedColor,
                  child:
                      const Icon(Icons.texture, color: Colors.white, size: 20),
                )
              : Image.asset(
                  bg.asset,
                  fit: BoxFit.cover,
                ),
        ),
      );
    }
    return ListTile(
      leading: leading,
      title: Text(bg.displayName),
      subtitle: Text(
        isCustom
            ? '从相册选择自定义图片'
            : '${_brightnessLabel(bg.brightness)} · #${bg.seedColor.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}',
        style: const TextStyle(fontSize: 11),
      ),
      trailing: isSelected
          ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary)
          : null,
      onTap: onTap,
    );
  }

  /// Opens the system image picker, copies the picked file into the app's
  /// documents directory, and activates it as the background theme.
  Future<void> _pickCustomImage() async {
    final picker = ImagePicker();
    try {
      final xFile = await picker.pickImage(
        source: ImageSource.gallery,
      );
      if (xFile == null) return;
      await ref
          .read(themeNotifierProvider.notifier)
          .setCustomBackground(File(xFile.path));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已设置自定义背景')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('选择图片失败: $e')),
        );
      }
    }
  }

  String _brightnessLabel(Brightness b) => b == Brightness.dark ? '黑暗' : '明亮';

  static const _sortFieldValues = <String>{
    'vote',
    'finished',
    'rating',
    'started',
    'added',
    'lastmod',
    'released',
    'votecount',
    'title',
  };

  String _sortFieldLabel(String field) => switch (field) {
        'vote' => '我的投票分数',
        'finished' => '游玩结束时间',
        'rating' => 'VNDB 平均分',
        'started' => '开始游玩时间',
        'added' => '添加时间',
        'lastmod' => '修改时间',
        'released' => '发行日期',
        'votecount' => '投票人数',
        'title' => '作品标题',
        _ => field,
      };

  bool _isDateSort(String field) =>
      field == 'finished' ||
      field == 'started' ||
      field == 'added' ||
      field == 'lastmod' ||
      field == 'released';

  String _directionLabel(String field, bool reverse) {
    if (_isDateSort(field)) {
      return reverse ? '从高到低（最新优先）' : '从低到高（最早优先）';
    }
    return reverse ? '从高到低' : '从低到高';
  }

  String _sortFieldDescription(String field, bool reverse) =>
      '${_sortFieldLabel(field)} · ${_directionLabel(field, reverse)}';

  String _directionSwitchTitle(String field) =>
      '${_sortFieldLabel(field)}：${_isDateSort(field) ? '最新优先' : '从高到低'}';

  String _directionSwitchSubtitle(String field, bool reverse) =>
      '当前为 ${_directionLabel(field, reverse)}（可按排序方式分别记忆）';

  Future<void> _pickListSortDirections(BuildContext context) async {
    const configurableFields = <String>[
      'vote',
      'finished',
      'rating',
      'started',
      'added',
      'lastmod',
      'released',
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, dialogRef, _) {
          final settings = dialogRef.watch(themeNotifierProvider);
          final notifier = dialogRef.read(themeNotifierProvider.notifier);
          return AlertDialog(
            title: const Text('分别设置列表排序方向'),
            content: SizedBox(
              width: 340,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final field in configurableFields)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_sortFieldLabel(field)),
                      subtitle: Text(
                        _directionLabel(
                          field,
                          settings.isListSortReverse(field),
                        ),
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: DropdownButton<bool>(
                        value: settings.isListSortReverse(field),
                        underline: const SizedBox(),
                        items: [
                          DropdownMenuItem(
                            value: true,
                            child: Text(_isDateSort(field) ? '从新到旧' : '从高到低'),
                          ),
                          DropdownMenuItem(
                            value: false,
                            child: Text(_isDateSort(field) ? '从旧到新' : '从低到高'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            notifier.setListSortDirection(field, val);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('完成'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ColorIndicator extends StatelessWidget {
  const _ColorIndicator({required this.color, this.onTap});
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: Theme.of(context).colorScheme.outline,
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return SectionHeader(
      title: text,
      icon: icon,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
    );
  }
}

class _OrderItemData {
  const _OrderItemData({
    required this.key,
    required this.label,
    required this.icon,
  });
  final String key;
  final String label;
  final IconData icon;
}

class _CustomOrderScaffold extends StatelessWidget {
  const _CustomOrderScaffold({
    required this.title,
    required this.description,
    required this.items,
    required this.onMove,
    required this.onReorderItem,
    required this.onReset,
    this.onRemove,
    this.hiddenItems = const [],
    this.onRestore,
  });

  final String title;
  final String description;
  final List<_OrderItemData> items;
  final void Function(int from, int to) onMove;
  final void Function(int oldIndex, int newIndex) onReorderItem;
  final VoidCallback onReset;
  final void Function(int index)? onRemove;
  final List<_OrderItemData> hiddenItems;
  final void Function(String key)? onRestore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('恢复默认'),
            onPressed: onReset,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Text(
              description,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? const Center(child: Text('当前没有显示任何模块，可从下方恢复'))
                : ReorderableListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      hiddenItems.isEmpty
                          ? MediaQuery.paddingOf(context).bottom + 24
                          : 8,
                    ),
                    buildDefaultDragHandles: false,
                    itemCount: items.length,
                    onReorderItem: onReorderItem,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return Padding(
                        key: ValueKey(item.key),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: GlassCard(
                          borderRadius: 18,
                          enableBlur: false,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color:
                                      scheme.primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(item.icon,
                                    size: 18, color: scheme.primary),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.label,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                    Text(
                                      '第 ${index + 1} 位',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.arrow_upward_rounded,
                                    size: 18),
                                tooltip: '上移',
                                visualDensity: VisualDensity.compact,
                                onPressed: index > 0
                                    ? () => onMove(index, index - 1)
                                    : null,
                              ),
                              IconButton(
                                icon: const Icon(Icons.arrow_downward_rounded,
                                    size: 18),
                                tooltip: '下移',
                                visualDensity: VisualDensity.compact,
                                onPressed: index < items.length - 1
                                    ? () => onMove(index, index + 1)
                                    : null,
                              ),
                              if (onRemove != null)
                                IconButton(
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: scheme.error,
                                  ),
                                  tooltip: '从首页移除',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => onRemove!(index),
                                ),
                              ReorderableDragStartListener(
                                index: index,
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(Icons.drag_handle_rounded),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (hiddenItems.isNotEmpty && onRestore != null)
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 220),
              padding: EdgeInsets.fromLTRB(
                14,
                10,
                14,
                MediaQuery.paddingOf(context).bottom + 14,
              ),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '已隐藏模块（${hiddenItems.length}，点击恢复显示）',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final h in hiddenItems)
                            ActionChip(
                              avatar: Icon(h.icon, size: 16),
                              label: Text('+ ${h.label}'),
                              onPressed: () => onRestore!(h.key),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Page allowing the user to customize the display order and visibility of Home
/// modules via drag-and-drop, up/down buttons, or remove/restore controls.
class _HomeLayoutOrderPage extends ConsumerStatefulWidget {
  const _HomeLayoutOrderPage();

  @override
  ConsumerState<_HomeLayoutOrderPage> createState() =>
      _HomeLayoutOrderPageState();
}

class _HomeLayoutOrderPageState extends ConsumerState<_HomeLayoutOrderPage> {
  late List<HomeModule> _order;
  late Set<HomeModule> _hidden;

  @override
  void initState() {
    super.initState();
    final theme = ref.read(themeNotifierProvider);
    _order = List<HomeModule>.from(theme.homeModuleOrder);
    _hidden = Set<HomeModule>.from(theme.hiddenHomeModules);
  }

  List<HomeModule> get _visible =>
      _order.where((m) => !_hidden.contains(m)).toList();

  List<HomeModule> get _hiddenOrdered =>
      _order.where((m) => _hidden.contains(m)).toList();

  void _saveOrder() {
    ref.read(themeNotifierProvider.notifier).setHomeModuleOrder(_order);
  }

  void _saveHidden() {
    ref.read(themeNotifierProvider.notifier).setHiddenHomeModules(_hidden);
  }

  void _moveVisible(int from, int to) {
    final visible = _visible;
    if (to < 0 || to >= visible.length || from == to) return;
    setState(() {
      final moved = visible.removeAt(from);
      visible.insert(to, moved);
      _order = [...visible, ..._hiddenOrdered];
    });
    _saveOrder();
  }

  void _removeVisible(int index) {
    final visible = _visible;
    if (index < 0 || index >= visible.length) return;
    final target = visible[index];
    setState(() {
      _hidden.add(target);
    });
    _saveHidden();
  }

  void _restoreModule(String key) {
    final target = HomeModule.fromId(key);
    if (target == null) return;
    setState(() {
      _hidden.remove(target);
      _order.remove(target);
      _order.add(target);
    });
    ref.read(themeNotifierProvider.notifier).setHomeLayout(_order, _hidden);
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final hidden = _hiddenOrdered;
    return _CustomOrderScaffold(
      title: '首页模块排序',
      description: '长按右侧把手拖动或点上下箭头排序；点击垃圾桶可将模块从首页隐藏，随时可在下方恢复。',
      items: [
        for (final m in visible)
          _OrderItemData(key: m.id, label: m.label, icon: m.icon),
      ],
      hiddenItems: [
        for (final m in hidden)
          _OrderItemData(key: m.id, label: m.label, icon: m.icon),
      ],
      onMove: _moveVisible,
      onReorderItem: (oldIndex, newIndex) {
        final nextVisible = List<HomeModule>.from(visible);
        final item = nextVisible.removeAt(oldIndex);
        nextVisible.insert(newIndex, item);
        setState(() {
          _order = [...nextVisible, ...hidden];
        });
        _saveOrder();
      },
      onRemove: _removeVisible,
      onRestore: _restoreModule,
      onReset: () {
        setState(() {
          _order = List<HomeModule>.from(HomeModule.values);
          _hidden = {};
        });
        ref.read(themeNotifierProvider.notifier).resetHomeModuleOrder();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已恢复默认首页模块与显示顺序')),
        );
      },
    );
  }
}

/// Page allowing the user to customize the display order of tabs on UserListPage.
class _ListTabOrderPage extends ConsumerStatefulWidget {
  const _ListTabOrderPage();

  @override
  ConsumerState<_ListTabOrderPage> createState() => _ListTabOrderPageState();
}

class _ListTabOrderPageState extends ConsumerState<_ListTabOrderPage> {
  late List<String> _orderKeys;

  @override
  void initState() {
    super.initState();
    _orderKeys = List<String>.from(
      ref.read(themeNotifierProvider).listTabOrder,
    );
  }

  void _save(List<String> next) {
    ref.read(themeNotifierProvider.notifier).setListTabOrder(next);
  }

  List<_OrderItemData> _buildItems() {
    final labelsAsync = ref.watch(userLabelsProvider);
    final apiLabels = labelsAsync.valueOrNull ?? const <UlistLabelDef>[];
    final byKey = <String, _OrderItemData>{
      for (final d in ListTabDef.defaults)
        d.key: _OrderItemData(key: d.key, label: d.label, icon: d.icon),
    };
    for (final l in apiLabels) {
      if (l.id == 0) continue;
      final key = l.id.toString();
      if (byKey.containsKey(key)) continue;
      byKey[key] = _OrderItemData(
        key: key,
        label: '${l.label}（自定义）',
        icon: Icons.label_outline_rounded,
      );
    }

    final result = <_OrderItemData>[];
    for (final key in _orderKeys) {
      final item = byKey.remove(key);
      if (item != null) result.add(item);
    }
    result.addAll(byKey.values);
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final items = _buildItems();
    final visibleKeys = items.map((e) => e.key).toList();

    return _CustomOrderScaffold(
      title: '列表标签排序',
      description: '长按右侧把手拖动，或点击上下箭头调整「全部 / 在玩 / 已完成」等标签的显示顺序（实时保存）。',
      items: items,
      onMove: (from, to) {
        if (to < 0 || to >= visibleKeys.length || from == to) return;
        final next = List<String>.from(visibleKeys);
        final moved = next.removeAt(from);
        next.insert(to, moved);
        setState(() => _orderKeys = next);
        _save(next);
      },
      onReorderItem: (oldIndex, newIndex) {
        final next = List<String>.from(visibleKeys);
        final moved = next.removeAt(oldIndex);
        next.insert(newIndex, moved);
        setState(() => _orderKeys = next);
        _save(next);
      },
      onReset: () {
        setState(() {
          _orderKeys = List<String>.from(ListTabDef.defaultKeys);
        });
        ref.read(themeNotifierProvider.notifier).resetListTabOrder();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已恢复默认列表标签顺序')),
        );
      },
    );
  }
}
