import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'pages/downloaded_page.dart';
import 'pages/favorites_page.dart';
import 'pages/history_page.dart';
import 'pages/home_page.dart';
import 'pages/ranking_page.dart';
import 'pages/search_page.dart';
import 'pages/settings_page.dart';
import 'services/favorite_store.dart';
import 'services/history_store.dart';
import 'services/native_bridge.dart';
import 'services/settings_store.dart';
import 'services/update_checker.dart';
import 'widgets/update_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  final native = NativeBridge();
  var defaultDir = await native.getDefaultDownloadDir();
  if (defaultDir.isEmpty) {
    defaultDir = '${Directory.systemTemp.path}/Comic_Download';
  }
  final cacheDir = await native.getImageCacheDir();
  final config = ConfigStore(preferences, defaultDir, native);
  await config.load();
  await native.setForcePortrait(config.value.forcePortrait);
  final history = HistoryStore(preferences);
  await history.load(legacyJson: config.legacyHistoryJson);
  final favorites = FavoriteStore(preferences);
  await favorites.load();
  final state = AppState(
    config: config,
    history: history,
    favorites: favorites,
    native: native,
    cacheDirectory: cacheDir,
  );
  runApp(ComicDownloaderApp(state: state));
}

class ComicDownloaderApp extends StatefulWidget {
  final AppState state;

  const ComicDownloaderApp({super.key, required this.state});

  @override
  State<ComicDownloaderApp> createState() => _ComicDownloaderAppState();
}

class _ComicDownloaderAppState extends State<ComicDownloaderApp> {
  @override
  void dispose() {
    widget.state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state.config,
      builder: (context, _) {
        final config = widget.state.config.value;
        final lightSeed = switch (config.themePreset) {
          1 => const Color(0xfff39c12),
          2 => Color(config.customBarLight),
          _ => const Color(0xff5b67f1),
        };
        final darkSeed = switch (config.themePreset) {
          1 => const Color(0xffc98a3f),
          2 => Color(config.customBarDark),
          _ => const Color(0xff8f96ff),
        };
        return MaterialApp(
          title: '漫画下载器',
          debugShowCheckedModeBanner: false,
          themeMode: switch (config.themeMode) {
            1 => ThemeMode.light,
            2 => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          theme: _theme(lightSeed, Brightness.light, config),
          darkTheme: _theme(darkSeed, Brightness.dark, config),
          builder: (context, child) {
            final media = MediaQuery.of(context);
            // 界面缩放：整体放大/缩小；字体缩放：只放大/缩小文字。
            final preset = config.presetScalePercent;
            final uiPercent = config.customScale
                ? config.uiScalePercent
                : preset;
            final fontPercent = config.customScale
                ? config.fontScalePercent
                : preset;
            final uiScale = (uiPercent / 100).clamp(0.5, 1.5);
            final fontScale = (fontPercent / 100).clamp(0.5, 1.5);
            final scaled = MediaQuery(
              data: media.copyWith(
                size: media.size / uiScale,
                padding: media.padding / uiScale,
                viewInsets: media.viewInsets / uiScale,
                viewPadding: media.viewPadding / uiScale,
                devicePixelRatio: media.devicePixelRatio * uiScale,
                textScaler: TextScaler.linear(fontScale),
              ),
              child: child ?? const SizedBox.shrink(),
            );
            if ((uiScale - 1).abs() < 0.005) return scaled;
            // 用 FittedBox 把缩小后的画布拉伸回屏幕，等价于整体缩放 UI（含字体）。
            return FittedBox(
              fit: BoxFit.fill,
              child: SizedBox(
                width: media.size.width / uiScale,
                height: media.size.height / uiScale,
                child: scaled,
              ),
            );
          },
          home: MainShell(state: widget.state),
        );
      },
    );
  }

  ThemeData _theme(Color seed, Brightness brightness, AppConfig config) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );
    final background = brightness == Brightness.light && config.themePreset == 2
        ? Color(config.customBgLight)
        : brightness == Brightness.dark && config.themePreset == 2
        ? Color(config.customBgDark)
        : scheme.surface;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        backgroundColor: seed,
        foregroundColor:
            ThemeData.estimateBrightnessForColor(seed) == Brightness.dark
            ? Colors.white
            : Colors.black87,
        centerTitle: false,
      ),
      cardTheme: const CardThemeData(margin: EdgeInsets.zero),
      inputDecorationTheme: const InputDecorationTheme(filled: true),
    );
  }
}

class MainShell extends StatefulWidget {
  final AppState state;

  const MainShell({super.key, required this.state});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  static const _titles = <String>['主页', '推荐', '搜索', '已下载', '设置'];
  final GlobalKey<DownloadedPageState> _downloadedKey =
      GlobalKey<DownloadedPageState>();
  late final List<Widget> _pages;
  int _index = 0;
  bool _updateChecked = false;

  @override
  void initState() {
    super.initState();
    _pages = <Widget>[
      HomePage(state: widget.state),
      RankingPage(state: widget.state),
      SearchPage(state: widget.state),
      DownloadedPage(key: _downloadedKey, state: widget.state),
      SettingsPage(state: widget.state),
    ];
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    await widget.state.initialize();
    await _autoCheckUpdate();
  }

  Future<void> _autoCheckUpdate() async {
    if (_updateChecked || !widget.state.config.value.autoUpdateCheck) return;
    _updateChecked = true;
    try {
      final info = await UpdateChecker().fetch();
      if (!mounted ||
          UpdateChecker.compareVersion(appVersion, info.version) >= 0) {
        return;
      }
      var disableAutoCheck = await showUpdateDialog(
        context,
        info,
        showAutoRemind: true,
      );
      if (disableAutoCheck) {
        await widget.state.config.save(
          widget.state.config.value.copyWith(autoUpdateCheck: false),
        );
      }
    } catch (_) {
      // 启动自动检查失败保持静默，设置页可手动检查并查看错误。
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state.config,
      // 返回键规则：非主页标签先回主页，主页再按一次才退出程序。
      builder: (context, _) => PopScope(
        canPop: _index == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || !mounted) return;
          setState(() => _index = 0);
        },
        child: Scaffold(
        appBar: AppBar(
          title: Text(_titles[_index]),
          actions: [
            IconButton(
              tooltip: '收藏夹',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FavoritesPage(state: widget.state),
                  ),
                );
              },
              icon: const Icon(Icons.star_border),
            ),
            if (widget.state.config.value.showHistoryButton)
              IconButton(
                tooltip: '阅读历史',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => HistoryPage(state: widget.state),
                    ),
                  );
                },
                icon: const Icon(Icons.history),
              ),
          ],
        ),
        body: IndexedStack(index: _index, children: _pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (index) {
            setState(() => _index = index);
            if (index == 3) _downloadedKey.currentState?.refresh();
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: '主页',
            ),
            NavigationDestination(
              icon: Icon(Icons.leaderboard_outlined),
              selectedIcon: Icon(Icons.leaderboard),
              label: '推荐',
            ),
            NavigationDestination(icon: Icon(Icons.search), label: '搜索'),
            NavigationDestination(
              icon: Icon(Icons.download_done_outlined),
              selectedIcon: Icon(Icons.download_done),
              label: '已下载',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: '设置',
            ),
          ],
        ),
        ),
      ),
    );
  }
}
