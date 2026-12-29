import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../services/legacy_migrator.dart';
import '../services/settings_store.dart';
import '../services/update_checker.dart';
import '../widgets/update_dialog.dart';
import 'online_reader_page.dart';

class SettingsPage extends StatefulWidget {
  final AppState state;

  const SettingsPage({super.key, required this.state});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late AppConfig _config;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late final TextEditingController _downloadDir;
  late final TextEditingController _retryTimes;
  late final TextEditingController _maxConcurrent;
  late final FocusNode _downloadDirFocus;
  late final FocusNode _retryTimesFocus;
  late final FocusNode _maxConcurrentFocus;
  bool _obscurePassword = true;
  bool _pickingDirectory = false;
  bool _savingAccount = false;
  bool _checkingUpdate = false;
  bool _migrating = false;
  int? _cacheBytes;

  @override
  void initState() {
    super.initState();
    _config = widget.state.config.value;
    _username = TextEditingController(text: _config.username);
    _password = TextEditingController(text: _config.password);
    _downloadDir = TextEditingController(text: _config.downloadDir);
    _retryTimes = TextEditingController(text: '${_config.retryTimes}');
    _maxConcurrent = TextEditingController(text: '${_config.maxConcurrent}');
    _downloadDirFocus = FocusNode()
      ..addListener(() {
        if (!_downloadDirFocus.hasFocus) _saveDownloadDirectory();
      });
    _retryTimesFocus = FocusNode()
      ..addListener(() {
        if (!_retryTimesFocus.hasFocus) _saveRetryTimes();
      });
    _maxConcurrentFocus = FocusNode()
      ..addListener(() {
        if (!_maxConcurrentFocus.hasFocus) _saveMaxConcurrent();
      });
    widget.state.addListener(_onStateChanged);
    _loadCacheSize();
  }

  DateTime _lastCacheLoad = DateTime.now();

  /// 缓存被自动清理后刷新展示的占用大小（限流，避免频繁统计目录）。
  void _onStateChanged() {
    if (!mounted) return;
    final now = DateTime.now();
    if (now.difference(_lastCacheLoad).inSeconds < 8) return;
    _lastCacheLoad = now;
    _loadCacheSize();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    _username.dispose();
    _password.dispose();
    _downloadDir.dispose();
    _retryTimes.dispose();
    _maxConcurrent.dispose();
    _downloadDirFocus.dispose();
    _retryTimesFocus.dispose();
    _maxConcurrentFocus.dispose();
    super.dispose();
  }

  Future<void> _loadCacheSize() async {
    try {
      final size = await widget.state.native.getCacheSize();
      if (mounted) setState(() => _cacheBytes = size);
    } catch (_) {}
  }

  Future<void> _pickDownloadDirectory() async {
    if (_pickingDirectory) return;
    setState(() => _pickingDirectory = true);
    try {
      final selected = await widget.state.native.pickDownloadDirectory();
      if (!mounted || selected == null || selected.isEmpty) return;
      setState(() => _downloadDir.text = selected);
      await _saveDownloadDirectory();
    } catch (e) {
      _message(e.toString().replaceFirst('PlatformException: ', ''));
    } finally {
      if (mounted) setState(() => _pickingDirectory = false);
    }
  }

  Future<void> _restoreDefaultDirectory() async {
    _downloadDir.text = widget.state.config.defaultDownloadDir;
    await _saveDownloadDirectory();
  }

  Future<void> _saveDownloadDirectory() async {
    final directory = _downloadDir.text.trim();
    if (directory == _config.downloadDir) return;
    if (directory.isEmpty) {
      _downloadDir.text = _config.downloadDir;
      _message('下载目录不能为空，已恢复原目录');
      return;
    }
    try {
      await Directory(directory).create(recursive: true);
      await _commitConfig(
        _config.copyWith(downloadDir: directory),
        successMessage: '下载目录已自动保存',
      );
    } catch (e) {
      _message('下载目录保存失败: $e');
    }
  }

  void _saveRetryTimes() {
    final value = int.tryParse(_retryTimes.text.trim());
    if (value == null || value < 1 || value > 99) {
      _retryTimes.text = '${_config.retryTimes}';
      _message('重试次数须为 1-99，已恢复原值');
      return;
    }
    if (value == _config.retryTimes) return;
    _commitConfig(_config.copyWith(retryTimes: value));
  }

  void _saveMaxConcurrent() {
    final value = int.tryParse(_maxConcurrent.text.trim());
    if (value == null || value < 1 || value > 50) {
      _maxConcurrent.text = '${_config.maxConcurrent}';
      _message('最大同步下载数须为 1-50，已恢复原值');
      return;
    }
    if (value == _config.maxConcurrent) return;
    _commitConfig(_config.copyWith(maxConcurrent: value));
  }

  Future<void> _commitConfig(
    AppConfig updated, {
    String? successMessage,
  }) async {
    _config = updated;
    if (mounted) setState(() {});
    try {
      await widget.state.config.save(updated);
      if (successMessage != null) _message(successMessage);
    } catch (e) {
      _message('设置自动保存失败: $e');
    }
  }

  Future<void> _saveAccount() async {
    setState(() => _savingAccount = true);
    try {
      final updated = _config.copyWith(
        username: _username.text.trim(),
        password: _password.text,
      );
      await widget.state.config.save(updated);
      _config = widget.state.config.value;
      _message('账号密码已保存');
    } catch (e) {
      _message('账号保存失败: $e');
    } finally {
      if (mounted) setState(() => _savingAccount = false);
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _clearCache() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清理缓存'),
        content: const Text('将清理封面、在线阅读和临时缓存，不会删除已下载漫画。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.state.native.clearCache();
    // 缓存文件已被删除，在线阅读器内存里的下载结果和已解码图片必须一起作废，
    // 否则再次阅读会直接命中指向已删除文件的缓存，表现为“图片加载失败”。
    ReaderImageCache.forgetAll();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await _loadCacheSize();
    _message('缓存已清理，已下载漫画未受影响');
  }

  Future<void> _checkUpdate() async {
    setState(() => _checkingUpdate = true);
    try {
      final info = await UpdateChecker().fetch();
      if (!mounted) return;
      if (UpdateChecker.compareVersion(appVersion, info.version) >= 0) {
        _message('当前已是最新版本（v$displayVersion）');
        return;
      }
      await showUpdateDialog(context, info);
    } catch (e) {
      _message('检查更新失败: $e');
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _showLicense() async {
    final license = await rootBundle.loadString('assets/LICENSE');
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => FractionallySizedBox(
        widthFactor: 0.9,
        heightFactor: 0.75,
        child: Dialog(
          insetPadding: EdgeInsets.zero,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'GNU General Public License v3.0',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: SelectableText(
                    license,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 迁移旧版下载内容：申请权限 → 探测旧目录 → 确认 → 转换迁移 → 补全封面与信息。
  Future<void> _migrateLegacy() async {
    if (_migrating) return;
    if (!await _ensureAllFilesAccess()) return;
    final migrator = LegacyMigrator();
    final legacyDir = await _readLegacyDownloadDir();
    try {
      final roots = await migrator.findRoots(
        _config.downloadDir,
        legacyDir: legacyDir,
      );
      final albums = await migrator.scanAlbums(roots);
      if (albums.isEmpty) {
        await _showNoLegacyDialog(roots);
        return;
      }
      await _confirmAndMigrate(migrator, albums);
    } catch (e) {
      _message('扫描旧版下载目录失败: $e');
    }
  }

  Future<bool> _ensureAllFilesAccess() async {
    if (await widget.state.native.hasAllFilesAccess()) return true;
    if (!mounted) return false;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('需要文件访问权限'),
        content: const Text(
          '导入旧版下载内容需要读取公共存储里的 Download/Comic_Download 目录，'
          '请授予「所有文件访问」权限后重试。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('去授权'),
          ),
        ],
      ),
    );
    if (proceed != true) return false;
    final granted = await widget.state.native.requestAllFilesAccess();
    if (!granted) _message('未获得文件访问权限，无法读取旧版下载目录');
    return granted;
  }

  Future<String> _readLegacyDownloadDir() async {
    try {
      final legacy = await widget.state.native.readLegacyData();
      final config = legacy['config'];
      if (config is Map) return config['downloadDir']?.toString() ?? '';
    } catch (_) {}
    return '';
  }

  Future<void> _showNoLegacyDialog(List<String> roots) async {
    if (!mounted) return;
    final manual = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('未检测到旧版下载内容'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('已检查以下目录：'),
            const SizedBox(height: 6),
            if (roots.isEmpty) const Text('（没有可读取的旧版目录）'),
            ...roots.map(
              (path) => Text('· $path', style: const TextStyle(fontSize: 12)),
            ),
            const SizedBox(height: 12),
            const Text(
              '如果旧版漫画保存在其他位置，可手动选择该文件夹进行导入。',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('手动选择文件夹'),
          ),
        ],
      ),
    );
    if (manual != true) return;
    final selected = await widget.state.native.pickDownloadDirectory();
    if (!mounted || selected == null || selected.isEmpty) return;
    final migrator = LegacyMigrator();
    try {
      final albums = await migrator.scanPath(selected);
      if (albums.isEmpty) {
        _message('所选文件夹中没有可迁移的旧版漫画');
        return;
      }
      await _confirmAndMigrate(migrator, albums);
    } catch (e) {
      _message('扫描所选文件夹失败: $e');
    }
  }

  Future<void> _confirmAndMigrate(
    LegacyMigrator migrator,
    List<LegacyAlbum> albums,
  ) async {
    if (!mounted) return;
    final preview = albums.take(8).map((album) => '· ${album.name}').join('\n');
    final rest = albums.length > 8 ? '\n… 其余 ${albums.length - 8} 部' : '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('迁移旧版下载内容'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('检测到 ${albums.length} 部旧版漫画：'),
              const SizedBox(height: 6),
              Text('$preview$rest', style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              Text(
                '目标目录：${_config.downloadDir}',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              const Text(
                '迁移会把图片移动到新目录结构（章节加 001_ 前缀），并补全缺失的封面与作者信息；'
                '旧目录中的漫画文件会被移走。',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('开始迁移'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _performMigration(migrator, albums);
  }

  Future<void> _performMigration(
    LegacyMigrator migrator,
    List<LegacyAlbum> albums,
  ) async {
    setState(() => _migrating = true);
    final progress = ValueNotifier<({int done, int total, String text})>((
      done: 0,
      total: albums.length,
      text: '正在准备迁移...',
    ));
    BuildContext? dialogContext;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          dialogContext = ctx;
          return AlertDialog(
            title: const Text('正在迁移'),
            content:
                ValueListenableBuilder<({int done, int total, String text})>(
                  valueListenable: progress,
                  builder: (_, value, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(
                        value: value.total == 0
                            ? null
                            : value.done / value.total,
                      ),
                      const SizedBox(height: 12),
                      Text(value.text),
                      const SizedBox(height: 4),
                      Text(
                        '${value.done}/${value.total}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
          );
        },
      ),
    );

    void closeProgress() {
      final ctx = dialogContext;
      if (ctx != null && ctx.mounted) Navigator.of(ctx).pop();
    }

    try {
      final result = await migrator.migrate(
        albums: albums,
        targetDir: _config.downloadDir,
        client: widget.state.client,
        native: widget.state.native,
        onProgress: (done, total, text) =>
            progress.value = (done: done, total: total, text: text),
      );
      widget.state.addLog(
        '旧版迁移完成：${result.albumCount} 部漫画、${result.fileCount} 张图片，'
        '失败 ${result.failedCount} 项，补全封面 ${result.coverFilled} 部、'
        '信息 ${result.infoFilled} 部',
      );
      closeProgress();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('迁移完成'),
          content: Text(
            '已迁移 ${result.albumCount} 部漫画、${result.fileCount} 张图片。\n'
            '失败 ${result.failedCount} 项，补全封面 ${result.coverFilled} 部、'
            '作者/简介 ${result.infoFilled} 部。\n'
            '前往「已下载」即可查看。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (e) {
      closeProgress();
      _message('迁移失败: $e');
    } finally {
      if (mounted) setState(() => _migrating = false);
    }
  }

  /// 展示 GPL-3.0 源码仓库地址，支持复制与跳转（测试/正式通道各自指向自己的库）。
  Future<void> _showSourceCode() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('源代码'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '本应用遵循 GPL-3.0 协议开源，源码可自由查看、克隆并按协议再分发。',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            SelectableText(
              sourceRepositoryUrl,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: sourceRepositoryUrl));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              _message('源码地址已复制');
            },
            child: const Text('复制链接'),
          ),
          FilledButton.icon(
            onPressed: () => launchUrl(
              Uri.parse(sourceRepositoryUrl),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('在浏览器打开'),
          ),
        ],
      ),
    );
  }

  void _showHelp() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('使用帮助'),
        content: const SingleChildScrollView(
          child: Text(
            '【主页】输入纯数字漫画 ID 或 JM 车牌号，可下载整本或进入章节阅读。\n\n'
            '【推荐/搜索】浏览排行榜，按作品、作者、标签等搜索，点击卡片查看详情；信息卡片中点击作者或标签可直接搜索对应作品。\n\n'
            '【收藏夹】顶栏星标进入，登录后点击右上角同步按钮拉取 JM 收藏，支持分组预览、批量下载与取消收藏；漫画详情页星标可收藏或取消收藏。\n\n'
            '【已下载】管理本地漫画，支持选择、多选删除、继续阅读与导出 PDF（保存到下载目录的 PDF 子文件夹）。删除会移除漫画文件本体。\n\n'
            '【阅读历史】点击历史恢复上次章节与页码；清除历史不会删除漫画文件。\n\n'
            '【阅读器】支持滚动/翻页、右到左和章节切换。\n\n'
            '【图片线路】自动测速选择低延迟线路，也可在主页手动切换。\n\n'
            '【下载】建议配置账号密码；取消下载会保留已完成内容，再次下载自动跳过已有图片。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _section('账号', [
          TextField(
            controller: _username,
            decoration: const InputDecoration(
              labelText: '用户名',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: _obscurePassword,
            decoration: InputDecoration(
              labelText: '密码',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(
                  _obscurePassword ? Icons.visibility : Icons.visibility_off,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '账号密码需手动保存，其他设置会自动保存。\n未配置账号时使用游客模式，部分线路可能限速。',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _savingAccount ? null : _saveAccount,
              icon: _savingAccount
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined, size: 18),
              label: const Text('保存账号'),
            ),
          ),
        ]),
        _section('下载与存储', [
          TextField(
            controller: _downloadDir,
            focusNode: _downloadDirFocus,
            onSubmitted: (_) => _saveDownloadDirectory(),
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: '下载目录',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SizedBox(
                height: 32,
                child: OutlinedButton.icon(
                  onPressed: _pickingDirectory ? null : _pickDownloadDirectory,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: Text(_pickingDirectory ? '正在选择...' : '选择文件夹'),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 32,
                child: OutlinedButton.icon(
                  onPressed: _restoreDefaultDirectory,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.restart_alt, size: 18),
                  label: const Text('恢复默认'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _retryTimes,
            focusNode: _retryTimesFocus,
            onSubmitted: (_) => _saveRetryTimes(),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '重试次数（1-99）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _maxConcurrent,
            focusNode: _maxConcurrentFocus,
            onSubmitted: (_) => _saveMaxConcurrent(),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '最大同步下载数（1-50）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              height: 32,
              child: FilledButton.tonalIcon(
                onPressed: _migrating ? null : _migrateLegacy,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: _migrating
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.move_to_inbox_outlined, size: 18),
                label: Text(_migrating ? '正在迁移...' : '迁移旧版下载文件'),
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '将旧版保存在 Download/Comic_Download 的漫画导入当前下载目录，'
            '并补全封面与作者信息。',
            style: TextStyle(fontSize: 12),
          ),
        ]),
        _section('缓存', [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('占用空间'),
            subtitle: Text(
              '封面、在线阅读与临时缓存：${_cacheBytes == null ? '计算中...' : _formatBytes(_cacheBytes!)}',
            ),
            trailing: TextButton(
              onPressed: _clearCache,
              child: const Text('清理'),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.auto_delete_outlined),
            title: const Text('自动清理缓存'),
            subtitle: const Text('启动时与下载完成后清理过期图片缓存，已下载漫画不受影响'),
            value: _config.autoCleanCache,
            onChanged: (value) {
              setState(() => _config = _config.copyWith(autoCleanCache: value));
              _commitConfig(_config);
            },
          ),
        ]),
        _section('阅读', [
          _dropdown<int>(
            label: '默认阅读模式',
            value: _config.readingMode,
            items: const {0: '滚动模式', 1: '翻页模式'},
            onChanged: (value) =>
                _config = _config.copyWith(readingMode: value),
          ),
          _switch(
            '从右到左翻页',
            _config.rightToLeft,
            (value) => _config = _config.copyWith(rightToLeft: value),
          ),
          _switch(
            '底部按钮切换章节',
            _config.buttonChapterSwitch,
            (value) => _config = _config.copyWith(buttonChapterSwitch: value),
          ),
          _switch(
            '显示阅读滚动条',
            _config.showScrollBar,
            (value) => _config = _config.copyWith(showScrollBar: value),
          ),
          _dropdown<int>(
            label: '图片质量',
            value: _config.imageQuality,
            items: const {0: '极速', 1: '均衡', 2: '质量', 3: '超级质量'},
            onChanged: (value) =>
                _config = _config.copyWith(imageQuality: value),
          ),
          _switch(
            '强制竖屏',
            _config.forcePortrait,
            (value) => _config = _config.copyWith(forcePortrait: value),
          ),
        ]),
        _section('外观与显示', [
          _dropdown<int>(
            label: '显示模式',
            value: _config.themeMode,
            items: const {0: '跟随系统', 1: '正常', 2: '黑夜'},
            onChanged: (value) => _config = _config.copyWith(themeMode: value),
          ),
          _dropdown<int>(
            label: '主题',
            value: _config.themePreset,
            items: const {0: '默认', 1: '经典橙', 2: '自定义颜色'},
            onChanged: (value) =>
                _config = _config.copyWith(themePreset: value),
          ),
          if (_config.themePreset == 2) ...[
            _colorTile(
              '浅色·顶栏颜色',
              _config.customBarLight,
              (value) => _commitConfig(_config.copyWith(customBarLight: value)),
            ),
            _colorTile(
              '浅色·背景颜色',
              _config.customBgLight,
              (value) => _commitConfig(_config.copyWith(customBgLight: value)),
            ),
            _colorTile(
              '深色·顶栏颜色',
              _config.customBarDark,
              (value) => _commitConfig(_config.copyWith(customBarDark: value)),
            ),
            _colorTile(
              '深色·背景颜色',
              _config.customBgDark,
              (value) => _commitConfig(_config.copyWith(customBgDark: value)),
            ),
          ],
          _dropdown<int>(
            label: '默认漫画显示形式',
            value: _config.layoutMode,
            items: const {0: '大卡片', 1: '中卡片', 2: '小卡片', 3: '列表'},
            onChanged: (value) => _config = _config.copyWith(layoutMode: value),
          ),
          _dropdown<int>(
            label: '界面与字体缩放',
            value: _config.customScale ? 0 : _config.presetScalePercent,
            items: const {
              90: '小 90%',
              100: '标准 100%',
              115: '大 115%',
              130: '特大 130%',
              0: '自定义',
            },
            onChanged: (value) {
              if (value == 0) {
                _commitConfig(_config.copyWith(customScale: true));
              } else {
                _commitConfig(
                  _config.copyWith(
                    customScale: false,
                    presetScalePercent: value,
                  ),
                );
              }
            },
          ),
          if (_config.customScale) ...[
            _ScaleSlider(
              label: '界面缩放（整体 UI + 字体）',
              value: _config.uiScalePercent,
              onChanged: (value) =>
                  _commitConfig(_config.copyWith(uiScalePercent: value)),
            ),
            _ScaleSlider(
              label: '字体缩放（仅文字）',
              value: _config.fontScalePercent,
              onChanged: (value) =>
                  _commitConfig(_config.copyWith(fontScalePercent: value)),
            ),
          ],
          _switch(
            '主页显示阅读历史按钮',
            _config.showHistoryButton,
            (value) => _config = _config.copyWith(showHistoryButton: value),
          ),
        ]),
        _section('更新与关于', [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.update_outlined),
            title: const Text('启动时自动检查更新'),
            subtitle: const Text('有新版本时在启动后弹出更新提示'),
            value: _config.autoUpdateCheck,
            onChanged: (value) {
              setState(
                () => _config = _config.copyWith(autoUpdateCheck: value),
              );
              _commitConfig(_config);
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.system_update_alt),
            title: const Text('检查更新'),
            subtitle: Text('当前版本 $displayVersion'),
            trailing: _checkingUpdate
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _checkingUpdate ? null : _checkUpdate,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.home_outlined),
            title: const Text('回家的路'),
            subtitle: const Text('打开禁漫天堂官方发布页'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => launchUrl(
              Uri.parse('https://jmcomicui.net/'),
              mode: LaunchMode.externalApplication,
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.help_outline),
            title: const Text('使用帮助'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showHelp,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.code),
            title: const Text('源代码'),
            subtitle: Text(sourceRepositorySubtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showSourceCode,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.gavel_outlined),
            title: const Text('开源许可 GPL-3.0'),
            subtitle: const Text('查看许可证全文'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showLicense,
          ),
        ]),
      ],
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _switch(String title, bool value, ValueChanged<bool> onChanged) {
    return SwitchListTile(
      title: Text(title),
      value: value,
      // 所在卡片已统一留 16 内边距，这里不再叠加，避免与其他选项错位。
      contentPadding: EdgeInsets.zero,
      onChanged: (changed) {
        onChanged(changed);
        _commitConfig(_config);
      },
    );
  }

  Widget _dropdown<T>({
    required String label,
    required T value,
    required Map<T, String> items,
    required ValueChanged<T> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<T>(
        initialValue: value,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        items: items.entries
            .map(
              (entry) => DropdownMenuItem<T>(
                value: entry.key,
                child: Text(entry.value),
              ),
            )
            .toList(),
        onChanged: (selected) {
          if (selected != null) {
            onChanged(selected);
            _commitConfig(_config);
          }
        },
      ),
    );
  }

  Widget _colorTile(String title, int value, ValueChanged<int> onChanged) {
    final color = Color(value);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '#${value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(width: 8),
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: () async {
        final picked = await showDialog<Color>(
          context: context,
          builder: (_) => _ColorPickerDialog(initial: color),
        );
        if (picked != null) onChanged(picked.toARGB32());
      },
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}

/// 主题颜色选择器：预设色板 + 十六进制输入，返回用户确认的颜色。
class _ColorPickerDialog extends StatefulWidget {
  final Color initial;

  const _ColorPickerDialog({required this.initial});

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  static const List<int> _palette = <int>[
    0xFF5B67F1,
    0xFF8F96FF,
    0xFF2196F3,
    0xFF00BCD4,
    0xFF009688,
    0xFF4CAF50,
    0xFF8BC34A,
    0xFFFFC107,
    0xFFFF9800,
    0xFFFF5722,
    0xFFF44336,
    0xFFE91E63,
    0xFF9C27B0,
    0xFF673AB7,
    0xFF795548,
    0xFF607D8B,
    0xFFF5F6FA,
    0xFFFFFFFF,
    0xFF121212,
    0xFF1E1E1E,
  ];

  late Color _color;
  late final TextEditingController _hex;

  @override
  void initState() {
    super.initState();
    _color = widget.initial;
    _hex = TextEditingController(text: _toHex(widget.initial));
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  static String _toHex(Color color) => color
      .toARGB32()
      .toRadixString(16)
      .padLeft(8, '0')
      .substring(2)
      .toUpperCase();

  void _applyHex(String raw) {
    final value = raw.trim().replaceAll('#', '');
    if (value.length != 6) return;
    final parsed = int.tryParse(value, radix: 16);
    if (parsed == null) return;
    setState(() => _color = Color(0xFF000000 | parsed));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('选择颜色'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: _color,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _hex,
                    decoration: const InputDecoration(
                      labelText: '十六进制颜色',
                      hintText: '5B67F1',
                      prefixText: '#',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: _applyHex,
                    onChanged: _applyHex,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _palette.map((value) {
                final color = Color(value);
                final selected = color.toARGB32() == _color.toARGB32();
                return InkWell(
                  onTap: () {
                    setState(() => _color = color);
                    _hex.text = _toHex(color);
                  },
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outlineVariant,
                        width: selected ? 3 : 1,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _color),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

/// 50%-150% 缩放条：支持滑块拖动（步长 1%）与文本框直接输入。
class _ScaleSlider extends StatefulWidget {
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  const _ScaleSlider({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  State<_ScaleSlider> createState() => _ScaleSliderState();
}

class _ScaleSliderState extends State<_ScaleSlider> {
  static const int _min = 50;
  static const int _max = 150;

  late double _current = widget.value.toDouble();
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.value}',
  );

  @override
  void didUpdateWidget(covariant _ScaleSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _current = widget.value.toDouble();
      _controller.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _apply(int percent, {bool commit = true}) {
    final value = percent.clamp(_min, _max);
    setState(() {
      _current = value.toDouble();
      _controller.text = '$value';
    });
    if (commit && value != widget.value) widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(widget.label, style: theme.textTheme.bodyMedium),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 86,
                child: TextField(
                  controller: _controller,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodyMedium,
                  decoration: const InputDecoration(
                    isDense: true,
                    suffixText: '%',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                  ),
                  onSubmitted: (text) =>
                      _apply(int.tryParse(text.trim()) ?? widget.value),
                  onTapOutside: (_) {
                    FocusScope.of(context).unfocus();
                    _apply(
                      int.tryParse(_controller.text.trim()) ?? widget.value,
                    );
                  },
                ),
              ),
            ],
          ),
          Slider(
            value: _current,
            min: _min.toDouble(),
            max: _max.toDouble(),
            divisions: _max - _min,
            label: '${_current.round()}%',
            onChanged: (value) => _apply(value.round(), commit: false),
            onChangeEnd: (value) => _apply(value.round()),
          ),
        ],
      ),
    );
  }
}
