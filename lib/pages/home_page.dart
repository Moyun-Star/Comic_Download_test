import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../services/download_manager.dart';
import 'album_page.dart';

class HomePage extends StatefulWidget {
  final AppState state;

  const HomePage({super.key, required this.state});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController _idController = TextEditingController();

  AppState get state => widget.state;

  @override
  void dispose() {
    _idController.dispose();
    super.dispose();
  }

  void _openAlbum() {
    final id = DownloadManager.normalizeId(_idController.text);
    if (id.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请输入漫画 ID')));
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AlbumPage(state: state, albumId: id),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final download = state.downloads;
        final status = state.initializing
            ? '正在初始化...'
            : state.isProbing
                ? '正在测速图片线路...'
                : state.initialized
                    ? '准备就绪'
                    : '尚未初始化';
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.download_for_offline_outlined,
                            color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 8),
                        const Text('漫画下载', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                        const Spacer(),
                        Text(status, style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _idController,
                      keyboardType: TextInputType.text,
                      decoration: InputDecoration(
                        labelText: '漫画 ID / JM 车牌号',
                        hintText: '例如 1461140 或 JM1461140',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.tag),
                        suffixIcon: IconButton(
                          onPressed: _idController.clear,
                          icon: const Icon(Icons.clear),
                        ),
                      ),
                      onSubmitted: (_) => download.start(_idController.text),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: download.isDownloading
                                ? null
                                : () => download.start(_idController.text),
                            icon: const Icon(Icons.download),
                            label: const Text('开始下载'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _openAlbum,
                            icon: const Icon(Icons.menu_book_outlined),
                            label: const Text('查看 / 阅读'),
                          ),
                        ),
                      ],
                    ),
                    if (download.isDownloading || download.phase != '空闲') ...[
                      const Divider(height: 28),
                      Row(
                        children: [
                          Expanded(child: Text(download.phase)),
                          if (download.isDownloading)
                            TextButton(onPressed: download.cancel, child: const Text('取消')),
                        ],
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: download.progress),
                      const SizedBox(height: 8),
                      Text('总计 ${download.total} · 已接收 ${download.received} · 错误 ${download.errors}'),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildDomainPanel(),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('运行日志', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Container(
                      height: 250,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: state.logs.isEmpty
                          ? const Center(child: Text('暂无日志'))
                          : ListView.builder(
                              padding: const EdgeInsets.all(10),
                              itemCount: state.logs.length,
                              itemBuilder: (_, index) => Padding(
                                padding: const EdgeInsets.only(bottom: 5),
                                child: Text(
                                  state.logs[index],
                                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDomainPanel() {
    final preferred = state.client.getPreferredImageDomain() ?? '未选择';
    final latencies = state.client.getImageDomainLatencies();
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.speed),
        title: const Text('图片线路'),
        subtitle: Text(preferred, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.isProbing)
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            IconButton(
              tooltip: '刷新并测速',
              onPressed: state.isProbing
                  ? null
                  : () async {
                      try {
                        await state.refreshDomains();
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('刷新失败: $e')));
                        }
                      }
                    },
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        children: latencies.map((entry) {
          final selected = entry.domain == preferred;
          return ListTile(
            dense: true,
            leading: Icon(selected ? Icons.check_circle : Icons.dns_outlined),
            title: Text(entry.domain, style: const TextStyle(fontSize: 13)),
            subtitle: Text(entry.latencyMs <= 0 ? '未测速或不可用' : '${entry.latencyMs} ms'),
            onTap: () => state.selectDomain(entry.domain),
          );
        }).toList(),
      ),
    );
  }
}
