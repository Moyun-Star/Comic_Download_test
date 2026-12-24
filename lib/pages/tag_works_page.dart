import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import 'search_page.dart';

/// 标签作品列表：复用搜索页并自动执行标签类型搜索。
class TagWorksPage extends StatelessWidget {
  final AppState state;
  final String tag;

  const TagWorksPage({super.key, required this.state, required this.tag});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('标签：$tag')),
      body: SearchPage(
        state: state,
        initialQuery: tag,
        initialMainTag: 3,
        autoSearch: true,
      ),
    );
  }
}
