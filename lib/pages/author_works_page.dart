import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import 'search_page.dart';

/// 作者作品列表：复用搜索页并自动执行作者类型搜索。
class AuthorWorksPage extends StatelessWidget {
  final AppState state;
  final String author;

  const AuthorWorksPage({super.key, required this.state, required this.author});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('作者：$author')),
      body: SearchPage(
        state: state,
        initialQuery: author,
        initialMainTag: 2,
        autoSearch: true,
      ),
    );
  }
}
