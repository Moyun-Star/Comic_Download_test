import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/update_checker.dart';

/// 更新弹窗：展示版本与更新内容，并提供多条下载线路。
///
/// 返回是否勾选“不再自动提醒”（仅供自动检查弹窗使用）。
Future<bool> showUpdateDialog(
  BuildContext context,
  UpdateInfo info, {
  bool showAutoRemind = false,
}) async {
  var disableAutoCheck = false;
  // 内容限高并内部滚动，避免更新内容较长时弹窗占满整屏。
  final maxHeight = MediaQuery.sizeOf(context).height * 0.5;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        title: const Text(
          '发现新版本',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('当前版本：$appVersion\n最新版本：${info.version}'),
                if (info.releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('更新内容：\n${info.releaseNotes}'),
                ],
                const SizedBox(height: 16),
                const Text(
                  '下载线路',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                ...info.lines.map(
                  (line) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => launchUrl(
                          Uri.parse(line.url),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.download, size: 18),
                        label: Text(line.name),
                      ),
                    ),
                  ),
                ),
                if (showAutoRemind)
                  CheckboxListTile(
                    value: disableAutoCheck,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('不再自动提醒'),
                    onChanged: (value) =>
                        setDialogState(() => disableAutoCheck = value ?? false),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('稍后'),
          ),
        ],
      ),
    ),
  );
  return disableAutoCheck;
}
