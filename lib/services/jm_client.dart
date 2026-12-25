import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as crypto;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/comic_models.dart';

class JmClient {
  // 域名列表与 jmcomic 2.7.16 的 JmModuleConfig 保持一致。
  static const _verifiedApiDomains = <String>[
    'www.cdnbtd.net',
    'www.cdnutc.cc',
    'www.cdnutc.me',
    'www.cdngwc.net',
    'www.cdngwc.club',
    'www.cdnutc.club',
  ];
  static const _defaultImageDomains = <String>[
    'cdn-msp.jmdanjonproxy.vip',
    'cdn-msp2.jmdanjonproxy.vip',
    'cdn-msp.jmdanjonproxy.xyz',
    'cdn-msp12.jmdanjonproxy.xyz',
    'cdn-msp.jmapiproxy1.cc',
    'cdn-msp.jmapiproxy2.cc',
    'cdn-msp.jmapiproxy3.cc',
    'cdn-msp2.jmapiproxy3.cc',
  ];
  static const _domainServerUrls = <String>[
    'https://rup4a04-c01.tos-ap-southeast-1.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c03.tos-cn-beijing.bytepluses.com.cn/newsvr-2025.txt',
  ];
  static const _tokenSecret = '185Hcomic3PAPP7R';
  static const _dataSecret = '185Hcomic3PAPP7R';
  static const _domainServerSecret = 'diosfjckwpqpdfjkvnqQjsik';
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 9; V1938CT Build/PQ3A.190705.11211812; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/91.0.4472.114 Safari/537.36';
  static const _probeTtlMs = 30 * 60 * 1000;
  static const _domainUpdateTtlMs = 6 * 60 * 60 * 1000;
  static const _restoredDomainMaxMs = 800;
  static const _maxInt = 0x7fffffffffffffff;

  final SharedPreferences preferences;
  final String cacheDirectory;
  final void Function(String message)? onLog;
  final void Function(bool probing)? onProbeState;
  final List<String> _apiDomains = <String>[..._verifiedApiDomains];
  final List<String> _imageDomains = <String>[..._defaultImageDomains];
  final Map<String, int> _probeResults = <String, int>{};
  final Map<String, String> _cookies = <String, String>{};
  final Map<String, AlbumDetail> _albumCache = <String, AlbumDetail>{};
  final Map<String, PhotoDetail> _photoCache = <String, PhotoDetail>{};
  final HttpClient _apiClient = _createClient(30, 20);
  final HttpClient _loginClient = _createClient(8, 6);
  final HttpClient _imageClient = _createClient(10, 60);
  final HttpClient _probeClient = _createClient(4, 8);
  final HttpClient _domainClient = _createClient(4, 4);

  String _currentApiDomain = _verifiedApiDomains.first;
  // 与 jmcomic 2.7.16 的 APP_VERSION 一致；初始化时会从域名服务器再拉最新值。
  String _appVersion = '2.1.15';
  String? _fastImageDomain;
  int _fastImageDomainAt = 0;
  bool _domainsUpdated = false;
  bool _probeRestored = false;
  bool _needsRestoreValidation = false;
  bool _isProbing = false;
  int _cacheSaveCount = 0;
  Future<void>? _initializeFuture;
  Future<void>? _probeFuture;

  JmClient({
    required this.preferences,
    required this.cacheDirectory,
    this.onLog,
    this.onProbeState,
  });

  bool get isProbing => _isProbing;

  /// 探测当前能否连通服务器，用于自动识别联网状态。
  Future<bool> probeNetwork() async {
    try {
      final socket = await Socket.connect(
        _currentApiDomain,
        443,
        timeout: const Duration(seconds: 4),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }
  bool get isImageDomainProbeFresh =>
      _fastImageDomainAt > 0 &&
      DateTime.now().millisecondsSinceEpoch - _fastImageDomainAt <= _probeTtlMs;

  static HttpClient _createClient(int connectSeconds, int maxConnections) {
    return HttpClient()
      ..connectionTimeout = Duration(seconds: connectSeconds)
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = maxConnections
      ..autoUncompress = true;
  }

  void _log(String message) => onLog?.call(message);

  static String _md5(String input) =>
      md5.convert(utf8.encode(input)).toString();

  static int _asInt(dynamic value, [int fallback = 0]) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static String _asString(dynamic value) {
    if (value == null) return '';
    if (value is List) {
      return value.map(_asString).where((s) => s.isNotEmpty).join(', ');
    }
    return value.toString();
  }

  Future<void> initialize() {
    if (_domainsUpdated) {
      _maybeReprobeImageDomains();
      return Future<void>.value();
    }
    final running = _initializeFuture;
    if (running != null) return running;
    final future = _initializeInternal();
    _initializeFuture = future;
    return future.whenComplete(() {
      if (identical(_initializeFuture, future)) _initializeFuture = null;
    });
  }

  Future<void> _initializeInternal() async {
    _restoreProbeFromPrefs();
    await _updateDomains();
    await _fetchSetting();
    _domainsUpdated = true;
    if (_needsRestoreValidation) {
      unawaited(ensureImageDomainsProbed().catchError((_) {}));
    } else {
      _maybeReprobeImageDomains();
    }
  }

  Future<void> _updateDomains({bool force = false}) async {
    if (!force) {
      final at = preferences.getInt('api_domains_updated_at') ?? 0;
      if (at > 0 &&
          DateTime.now().millisecondsSinceEpoch - at < _domainUpdateTtlMs) {
        return;
      }
    }
    final completer = Completer<List<String>?>();
    var remaining = _domainServerUrls.length;
    for (final url in _domainServerUrls) {
      unawaited(
        _fetchApiDomainsFromServer(url)
            .then((domains) {
              if (domains.isNotEmpty && !completer.isCompleted) {
                completer.complete(domains);
              }
            })
            .catchError((_) {})
            .whenComplete(() {
              remaining--;
              if (remaining == 0 && !completer.isCompleted) {
                completer.complete(null);
              }
            }),
      );
    }
    final domains = await completer.future.timeout(
      const Duration(seconds: 7),
      onTimeout: () => null,
    );
    if (domains == null || domains.isEmpty) {
      _log('使用默认域名列表');
      return;
    }
    _apiDomains
      ..clear()
      ..addAll(<String>{..._verifiedApiDomains, ...domains});
    _currentApiDomain = _apiDomains.first;
    await preferences.setInt(
      'api_domains_updated_at',
      DateTime.now().millisecondsSinceEpoch,
    );
    _log('域名更新成功: ${domains.length}个域名');
  }

  Future<List<String>> _fetchApiDomainsFromServer(String url) async {
    final request = await _domainClient.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
    final response = await request.close().timeout(const Duration(seconds: 6));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return <String>[];
    }
    var text = await utf8.decoder
        .bind(response)
        .join()
        .timeout(const Duration(seconds: 6));
    while (text.isNotEmpty && !RegExp(r'[A-Za-z0-9]').hasMatch(text[0])) {
      text = text.substring(1);
    }
    final decrypted = _decryptAesEcb(text, _domainServerSecret, '');
    final root = jsonDecode(decrypted) as Map<String, dynamic>;
    final servers = root['Server'];
    if (servers is! List) return <String>[];
    return servers.map(_asString).where((domain) => domain.isNotEmpty).toList();
  }

  Future<void> _fetchSetting() async {
    try {
      final data = await _requestJson(
        '/setting',
        const <String, String>{},
        initialize: false,
      );
      _registerImageDomain(_asString(data['img_host']));
      final version = _asString(data['jm3_version']);
      if (version.isNotEmpty) {
        _appVersion = version;
        _log('APP版本更新: $_appVersion');
      }
    } catch (e) {
      _log('Setting请求失败: $e');
    }
  }

  void _registerImageDomain(String imgHost) {
    var domain = imgHost.trim();
    domain = domain
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceAll(RegExp(r'/+$'), '');
    if (domain.isEmpty) return;
    if (_imageDomains.firstOrNull != domain) {
      _imageDomains
        ..remove(domain)
        ..insert(0, domain);
      _log('收录最新图床域名: $domain');
    }
  }

  Future<Map<String, dynamic>> _requestJson(
    String path,
    Map<String, String> query, {
    bool initialize = true,
  }) async {
    if (initialize) await this.initialize();
    final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final token = _md5('$ts$_tokenSecret');
    Object? lastError;
    final domains = <String>[
      _currentApiDomain,
      ..._apiDomains.where((d) => d != _currentApiDomain),
    ];
    for (final domain in domains) {
      try {
        final uri = Uri.https(domain, path, query);
        final request = await _apiClient
            .getUrl(uri)
            .timeout(const Duration(seconds: 30));
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set('token', token);
        request.headers.set('tokenparam', '$ts,$_appVersion');
        _applyCookies(request);
        final response = await request.close().timeout(
          const Duration(seconds: 60),
        );
        _storeCookies(response);
        final body = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 60));
        if (response.statusCode < 200 ||
            response.statusCode >= 300 ||
            body.isEmpty) {
          throw HttpException('HTTP ${response.statusCode}', uri: uri);
        }
        _currentApiDomain = domain;
        return _decryptApiResponse(body, ts);
      } catch (e) {
        lastError = e;
        _log('域名 $domain 请求失败: $e');
      }
    }
    throw Exception('所有 API 域名均请求失败: $lastError');
  }

  Map<String, dynamic> _decryptApiResponse(String responseBody, String ts) {
    var body = responseBody.trimLeft();
    while (body.startsWith('\uFEFF')) {
      body = body.substring(1).trimLeft();
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (e) {
      final preview = responseBody.length > 200
          ? responseBody.substring(0, 200)
          : responseBody;
      throw Exception('API响应不是有效JSON: $preview ($e)');
    }
    if (decoded is! Map) throw Exception('API响应格式不正确');
    final json = Map<String, dynamic>.from(decoded);
    final code = _asInt(json['code']);
    if (code != 200) {
      throw Exception('API返回错误: code=$code, msg=${_asString(json['msg'])}');
    }
    final data = _asString(json['data']);
    if (data.isEmpty) throw Exception('API返回数据为空');
    final decrypted = _decryptAesEcb(data, _dataSecret, ts);
    final result = jsonDecode(decrypted);
    if (result is! Map) throw Exception('API解密后的数据格式不正确');
    return Map<String, dynamic>.from(result);
  }

  static String _decryptAesEcb(String data, String secret, String ts) {
    final key = crypto.Key.fromUtf8(_md5('$ts$secret'));
    final engine = crypto.Encrypter(
      crypto.AES(key, mode: crypto.AESMode.ecb, padding: null),
    );
    final encrypted = Uint8List.fromList(
      base64.decode(base64.normalize(data.trim())),
    );
    final decrypted = engine.decryptBytes(crypto.Encrypted(encrypted));
    if (decrypted.isEmpty) return '';
    final padding = decrypted.last & 0xff;
    final length = padding > 0 && padding <= decrypted.length
        ? decrypted.length - padding
        : decrypted.length;
    return utf8.decode(decrypted.sublist(0, length));
  }

  Future<bool> login(String username, String password) async {
    if (username.trim().isEmpty) {
      _log('未配置账号密码，跳过登录');
      return true;
    }
    await initialize();
    final domains = <String>[
      _currentApiDomain,
      ..._apiDomains.where((d) => d != _currentApiDomain),
    ];
    for (final domain in domains) {
      try {
        _log('正在登录 (域名: $domain)...');
        final uri = Uri.https(domain, '/login');
        final request = await _loginClient
            .postUrl(uri)
            .timeout(const Duration(seconds: 8));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/x-www-form-urlencoded',
        );
        request.headers.set('origin', 'https://$domain');
        request.headers.set('referer', 'https://$domain/');
        _applyCookies(request);
        request.write(
          Uri(
            queryParameters: <String, String>{
              'username': username,
              'password': password,
              'id_remember': 'on',
              'login_remember': 'on',
              'submit_login': '',
            },
          ).query,
        );
        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
        _storeCookies(response);
        final body = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          try {
            final json = jsonDecode(body);
            if (json is Map &&
                json.containsKey('status') &&
                _asInt(json['status'], -1) != 1) {
              _log('登录失败: 账号或密码错误');
              return false;
            }
          } catch (_) {}
          if (body.contains('登入失敗') ||
              body.contains('帳號') ||
              body.contains('密码错误')) {
            _log('登录失败: 账号或密码错误');
            return false;
          }
          _currentApiDomain = domain;
          _log('登录成功 (域名: $domain)');
          return true;
        }
        if ((response.statusCode == 301 || response.statusCode == 302) &&
            response.headers.value(HttpHeaders.locationHeader) != null) {
          _currentApiDomain = domain;
          _log('登录成功 (重定向: $domain)');
          return true;
        }
        _log('登录返回 HTTP ${response.statusCode} (域名: $domain)');
      } catch (e) {
        _log('域名 $domain 登录异常: $e');
      }
    }
    _log('登录失败: 所有域名均无法登录');
    return false;
  }

  /// POST 表单并返回原始 JSON（收藏类接口只返回 code，不做 AES 解密）。
  Future<Map<String, dynamic>> _postForm(
    String path,
    Map<String, String> form,
  ) async {
    await initialize();
    final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final token = _md5('$ts$_tokenSecret');
    Object? lastError;
    final domains = <String>[
      _currentApiDomain,
      ..._apiDomains.where((d) => d != _currentApiDomain),
    ];
    for (final domain in domains) {
      try {
        final uri = Uri.https(domain, path);
        final request = await _apiClient
            .postUrl(uri)
            .timeout(const Duration(seconds: 20));
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set('token', token);
        request.headers.set('tokenparam', '$ts,$_appVersion');
        request.headers.set('Accept', 'application/json');
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/x-www-form-urlencoded',
        );
        _applyCookies(request);
        request.write(Uri(queryParameters: form).query);
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        _storeCookies(response);
        final body = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 30));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('HTTP ${response.statusCode}', uri: uri);
        }
        final decoded = jsonDecode(body);
        if (decoded is! Map) throw Exception('接口 $path 响应格式不正确');
        _currentApiDomain = domain;
        return Map<String, dynamic>.from(decoded);
      } catch (e) {
        lastError = e;
        _log('域名 $domain 请求失败: $e');
      }
    }
    throw Exception('所有 API 域名均请求失败: $lastError');
  }

  /// 移动端 /favorite 是 Toggle 接口：返回实际动作 add / remove。
  Future<String> _toggleFavorite(String albumId) async {
    final json = await _postForm('/favorite', <String, String>{'aid': albumId});
    final status = _asString(json['status']);
    if (status.isNotEmpty && status != 'ok') {
      final message = _asString(json['msg']);
      throw Exception(
        '收藏操作失败: ${message.isEmpty ? status : message}',
      );
    }
    return _asString(json['type']);
  }

  /// 明确地把本子设为已收藏 / 未收藏。
  ///
  /// 服务端只提供 Toggle，若实际动作与预期不符会自动再次请求回滚，避免状态被误翻转。
  Future<void> setFavorite(
    String albumId, {
    required bool favorite,
  }) async {
    final type = await _toggleFavorite(albumId);
    if (type.isEmpty) return;
    final nowFavorite = type == 'add';
    if (nowFavorite == favorite) return;
    final rollback = await _toggleFavorite(albumId);
    final restored = (rollback == 'add') == favorite;
    if (!restored) {
      throw Exception('收藏状态异常，自动还原失败，请稍后重试');
    }
    throw Exception(favorite ? '该漫画已在收藏夹中' : '该漫画不在收藏夹中');
  }

  /// 移动端收藏夹管理统一入口（POST /favorite_folder，按 type 区分动作）。
  Future<void> _editFavoriteFolder(Map<String, String> data) async {
    final json = await _postForm('/favorite_folder', data);
    final status = _asString(json['status']);
    if (status.isNotEmpty && status != 'ok') {
      final message = _asString(json['msg']);
      throw Exception(
        '收藏夹操作失败: ${message.isEmpty ? status : message}',
      );
    }
  }

  /// 新建收藏夹（服务端返回不含 FID，需再查一次列表）。
  Future<void> createFavoriteFolder(String name) {
    return _editFavoriteFolder(<String, String>{
      'type': 'add',
      'folder_name': name,
    });
  }

  /// 重命名收藏夹。
  Future<void> renameFavoriteFolder(String folderId, String name) {
    return _editFavoriteFolder(<String, String>{
      'type': 'edit',
      'folder_id': folderId,
      'folder_name': name,
    });
  }

  /// 删除收藏夹（服务端要求夹内为空）。
  Future<void> deleteFavoriteFolder(String folderId) {
    return _editFavoriteFolder(<String, String>{
      'type': 'del',
      'folder_id': folderId,
    });
  }

  /// 把已收藏的漫画移入指定收藏夹（服务端不接受默认夹 '0'）。
  Future<void> moveFavoriteAlbum(String albumId, String folderId) {
    return _editFavoriteFolder(<String, String>{
      'type': 'move',
      'folder_id': folderId,
      'aid': albumId,
    });
  }

  /// 把漫画移回默认收藏夹：move 不支持 '0'，改为取消收藏后重新收藏。
  Future<void> moveFavoriteToDefault(String albumId) async {
    await setFavorite(albumId, favorite: false);
    await setFavorite(albumId, favorite: true);
  }

  /// 只读取收藏夹列表（不含条目），默认收藏夹不在该列表中。
  Future<List<FavoriteFolder>> favoriteFolders() async {
    final data = await favoritePage(page: 1, folderId: '0');
    return data.folders
        .where(
          (folder) =>
              folder.name.isNotEmpty &&
              folder.folderId.isNotEmpty &&
              folder.folderId != '0',
        )
        .toList();
  }

  void _applyCookies(HttpClientRequest request) {
    if (_cookies.isNotEmpty) {
      request.headers.set(
        HttpHeaders.cookieHeader,
        _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
      );
    }
  }

  void _storeCookies(HttpClientResponse response) {
    for (final cookie in response.cookies) {
      _cookies[cookie.name] = cookie.value;
    }
  }

  Future<AlbumDetail> getAlbumDetail(String albumId) async {
    return _getAlbumDetail(albumId, 0);
  }

  Future<AlbumDetail> _getAlbumDetail(String albumId, int redirectDepth) async {
    final cached = _albumCache[albumId];
    if (cached != null) return cached;
    final json = await _requestJson('/album', <String, String>{'id': albumId});
    final redirectAid = _asString(json['redirect_aid']);
    if (redirectAid.isNotEmpty && redirectAid != albumId) {
      if (redirectDepth >= 3) throw Exception('本子ID重定向次数过多');
      final parent = await _getAlbumDetail(redirectAid, redirectDepth + 1);
      _albumCache[albumId] = parent;
      return parent;
    }
    final name = _asString(json['name']).isEmpty
        ? 'Unknown'
        : _asString(json['name']);
    final parsedId = _asString(json['id']).isEmpty
        ? albumId
        : _asString(json['id']);
    final episodes = <Episode>[];
    final series = json['series'];
    if (series is List) {
      for (var i = 0; i < series.length; i++) {
        final chapter = series[i];
        if (chapter is! Map) continue;
        final photoId = _asString(chapter['id']);
        if (photoId.isEmpty) continue;
        final sort = _asString(chapter['sort']).isEmpty
            ? '${i + 1}'
            : _asString(chapter['sort']);
        episodes.add(
          Episode(
            photoId: photoId,
            index: sort,
            title: _asString(chapter['name']),
          ),
        );
      }
    }
    if (name == 'Unknown' && episodes.isEmpty) {
      throw Exception('无法获取漫画信息，可能ID不存在或网络问题');
    }
    final List<Episode> finalEpisodes;
    if (episodes.isEmpty) {
      finalEpisodes = <Episode>[
        Episode(photoId: parsedId, index: '1', title: name),
      ];
    } else {
      final sorts = <String>{};
      final duplicateSort = episodes.any(
        (episode) => !sorts.add(episode.index.trim()),
      );
      final numericIds = episodes.every(
        (episode) => RegExp(r'^\d+$').hasMatch(episode.photoId),
      );
      if (duplicateSort && numericIds) {
        _log('检测到章节 sort 重复，改按 photoId 排序以纠正目录错位');
        episodes.sort(
          (a, b) => int.parse(a.photoId).compareTo(int.parse(b.photoId)),
        );
      } else {
        episodes.sort(compareEpisodes);
      }
      finalEpisodes = episodes;
    }
    final tags = <String>[];
    final rawTags = json['tags'];
    if (rawTags is List) {
      for (final tag in rawTags) {
        final value = tag is Map ? _asString(tag['name']) : _asString(tag);
        if (value.isNotEmpty) tags.add(value);
      }
    }
    var description = _asString(json['description']);
    if (description.isEmpty) description = _asString(json['synopsis']);
    if (description.isEmpty) description = _asString(json['summary']);
    final album = AlbumDetail(
      albumId: parsedId,
      scrambleId: '220980',
      name: name,
      episodes: finalEpisodes,
      author: _asString(json['author']),
      description: description,
      tags: tags,
    );
    _albumCache[albumId] = album;
    _log('获取本子详情: $name, 章节数: ${finalEpisodes.length}');
    return album;
  }

  /// 获取本子评论（`/ajax/forum_more`，与 jmcomic 的 album_pagination 一致）。
  /// 获取本子评论（与 jmcomic 的 album_pagination 一致：GET /forum）。
  Future<AlbumCommentPage> getAlbumComments(
    String albumId, {
    int page = 1,
    int pageSize = 10,
  }) async {
    final json = await _requestJson('/forum', <String, String>{
      'mode': 'all',
      'page': '$page',
      'aid': albumId,
    });
    final rawList = json['list'];
    final comments = <AlbumComment>[];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is Map) comments.add(_parseComment(item));
      }
    }
    final total = _asInt(json['total']);
    final hasMore = total > 0
        ? page * pageSize < total
        : comments.length >= pageSize;
    return AlbumCommentPage(
      total: total > 0 ? total : comments.length,
      comments: comments,
      hasMore: hasMore,
    );
  }

  AlbumComment _parseComment(Map<dynamic, dynamic> raw) {
    final replies = <AlbumComment>[];
    final rawReplies = raw['replys'] ?? raw['replies'];
    if (rawReplies is List) {
      for (final reply in rawReplies) {
        if (reply is Map) replies.add(_parseComment(reply));
      }
    }
    // is_spoiler 为布尔或 1/2/true；只有 spoiler 字段时，值 2 才表示剧透。
    final rawSpoiler = raw['is_spoiler'];
    final isSpoiler = rawSpoiler == null
        ? '${raw['spoiler']}' == '2'
        : const <String>{'1', '2', 'true'}.contains('$rawSpoiler'.toLowerCase());
    return AlbumComment(
      commentId: _asString(raw['CID'] ?? raw['cid'] ?? raw['comment_id']),
      nickname: _asString(raw['nickname'] ?? raw['username']),
      content: _stripCommentHtml(_asString(raw['content'])),
      time: _asString(raw['addtime'] ?? raw['created_at']),
      likes: _asInt(raw['likes'] ?? raw['like_count']),
      isSpoiler: isSpoiler,
      replies: replies,
    );
  }

  /// 评论正文是 HTML 片段，去掉标签并还原常见实体。
  static String _stripCommentHtml(String html) {
    var text = html.replaceAll(
      RegExp(r'<br\s*/?>', caseSensitive: false),
      '\n',
    );
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    return text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .trim();
  }

  Future<PhotoDetail> getPhotoDetail(String photoId) async {
    final cached = _photoCache[photoId];
    if (cached != null) return cached;
    final json = await _requestJson('/chapter', <String, String>{
      'id': photoId,
    });
    final rawImages = json['images'];
    final pages = rawImages is List
        ? rawImages.map(_asString).where((s) => s.isNotEmpty).toList()
        : <String>[];
    pages.sort(naturalCompareImageNames);
    if (pages.isEmpty) throw Exception('章节 $photoId 未获取到图片列表');
    final parsedId = _asString(json['id']).isEmpty
        ? photoId
        : _asString(json['id']);
    final photo = PhotoDetail(
      photoId: parsedId,
      scrambleId: '220980',
      name: _asString(json['name']).isEmpty
          ? 'Unknown'
          : _asString(json['name']),
      pageArr: pages,
      imageDomain: _imageDomainsInOrder().first,
    );
    _photoCache[photoId] = photo;
    _log(
      '获取章节详情: ${photo.name}, 图片数: ${pages.length}, 图片域名: ${photo.imageDomain}',
    );
    return photo;
  }

  Future<ComicPageResult> getRanking(String type, {int page = 1}) async {
    final json = await _requestJson('/categories/filter', <String, String>{
      'page': '$page',
      'c': '0',
      'order': '',
      'o': type,
    });
    return _parseComicPageResult(json);
  }

  Future<ComicPageResult> searchAlbums(
    String query, {
    int mainTag = 0,
    int page = 1,
    String order = 'mv',
    String time = 'a',
  }) async {
    final trimmed = query.trim();
    final json = await _requestJson('/search', <String, String>{
      'main_tag': '$mainTag',
      'search_query': trimmed,
      'page': '$page',
      'o': order,
      't': time,
    });
    var result = _parseComicPageResult(json);
    final redirectAid = _asString(json['redirect_aid']);
    if (redirectAid.isNotEmpty && result.items.isEmpty) {
      try {
        final album = await getAlbumDetail(redirectAid);
        return ComicPageResult(
          total: 1,
          items: <ComicItem>[
            ComicItem(
              albumId: album.albumId,
              name: album.name,
              coverUrl: getAlbumCoverUrl(album.albumId),
            ),
          ],
        );
      } catch (_) {
        return result;
      }
    }
    final keywords = trimmed
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (keywords.isEmpty) return result;
    if (mainTag == 2) {
      final filtered = result.items
          .where(
            (item) => keywords.any((keyword) {
              return item.author.toLowerCase().contains(keyword.toLowerCase());
            }),
          )
          .toList();
      result = ComicPageResult(total: result.total, items: filtered);
    } else if (mainTag == 1) {
      final filtered = result.items
          .where(
            (item) => keywords.any((keyword) {
              return item.name.toLowerCase().contains(keyword.toLowerCase());
            }),
          )
          .toList();
      result = ComicPageResult(total: result.total, items: filtered);
    }
    return result;
  }

  ComicPageResult _parseComicPageResult(Map<String, dynamic> json) {
    final content = json['content'];
    final items = <ComicItem>[];
    if (content is List) {
      for (final raw in content) {
        if (raw is! Map) continue;
        final id = _asString(raw['id']);
        if (id.isEmpty) continue;
        final rawTags = raw['tags'];
        final tags = rawTags is List
            ? rawTags.map(_asString).where((s) => s.isNotEmpty).toList()
            : <String>[];
        items.add(
          ComicItem(
            albumId: id,
            name: _asString(raw['name']).isEmpty
                ? 'Unknown'
                : _asString(raw['name']),
            author: _asString(raw['author']),
            tags: tags,
            coverUrl: getAlbumCoverUrl(id),
          ),
        );
      }
    }
    return ComicPageResult(total: _asInt(json['total']), items: items);
  }

  // ---------------------------------------------------------------- 收藏夹

  /// 收藏夹单页（同时返回自定义收藏夹列表 folder_list）。
  Future<FavoriteData> favoritePage({
    int page = 1,
    String folderId = '0',
  }) async {
    final json = await _requestJson('/favorite', <String, String>{
      'page': '$page',
      'folder_id': folderId,
      'o': 'mr',
    });
    final items = <ComicItem>[];
    final rawList = json['list'];
    if (rawList is List) {
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final id = _asString(raw['id']);
        if (id.isEmpty) continue;
        items.add(
          ComicItem(
            albumId: id,
            name: _asString(raw['name']).isEmpty
                ? 'Unknown'
                : _asString(raw['name']),
            author: _asString(raw['author']),
            coverUrl: getAlbumCoverUrl(id),
          ),
        );
      }
    }
    final folders = <FavoriteFolder>[];
    final rawFolders = json['folder_list'];
    if (rawFolders is List) {
      for (final raw in rawFolders) {
        if (raw is! Map) continue;
        final fid = _asString(raw['FID'] ?? raw['0']);
        final name = _asString(raw['name'] ?? raw['2']);
        folders.add(
          FavoriteFolder(
            folderId: fid,
            name: name,
            items: const <ComicItem>[],
          ),
        );
      }
    }
    return FavoriteData(
      total: _asInt(json['total'], items.length),
      folders: <FavoriteFolder>[
        if (items.isNotEmpty)
          FavoriteFolder(folderId: folderId, name: '', items: items),
        ...folders,
      ],
    );
  }

  /// 拉取某个收藏夹的全部页，直到达到 total 或出现空页。
  Future<List<ComicItem>> _favoriteFolderAll(
    String folderId,
    String label,
    void Function(String message)? onProgress,
  ) async {
    final result = <ComicItem>[];
    var page = 1;
    var total = 0;
    while (true) {
      final data = await favoritePage(page: page, folderId: folderId);
      if (page == 1) total = data.total;
      // folder_list 里的分组 items 均为空，实际条目在唯一非空分组里。
      final items = data.folders
          .where((folder) => folder.items.isNotEmpty)
          .expand((folder) => folder.items)
          .toList();
      if (items.isEmpty) break;
      result.addAll(items);
      if (label.isNotEmpty) {
        onProgress?.call(
          '$label：已读取 ${result.length}${total > 0 ? '/$total' : ''} 部',
        );
      }
      if (total > 0 && result.length >= total) break;
      page++;
      if (page > 500) break;
    }
    return result;
  }

  /// 拉取全部收藏（默认收藏夹 + 各自定义分组）。
  Future<FavoriteData> favoriteAll({
    void Function(String message)? onProgress,
  }) async {
    onProgress?.call('正在读取收藏夹列表...');
    final first = await favoritePage(page: 1, folderId: '0');
    final customFolders = first.folders
        .where((folder) => folder.folderId.isNotEmpty && folder.folderId != '0')
        .toList();

    final groups = <FavoriteFolder>[];
    final defaultItems = await _favoriteFolderAll('0', '默认收藏夹', onProgress);
    if (defaultItems.isNotEmpty) {
      groups.add(
        FavoriteFolder(folderId: '0', name: '默认收藏夹', items: defaultItems),
      );
    }
    for (final folder in customFolders) {
      final items = await _favoriteFolderAll(
        folder.folderId,
        '「${folder.name}」',
        onProgress,
      );
      groups.add(
        FavoriteFolder(folderId: folder.folderId, name: folder.name, items: items),
      );
    }
    return FavoriteData(
      folders: groups,
      total: groups.fold<int>(0, (sum, group) => sum + group.count),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  String buildImageUrl(String imageDomain, String photoId, String imgName) {
    return imgName.startsWith('/')
        ? 'https://$imageDomain$imgName'
        : 'https://$imageDomain/media/photos/$photoId/$imgName';
  }

  String getAlbumCoverUrl(String albumId) {
    return 'https://${_imageDomainsInOrder().first}/media/albums/$albumId.jpg';
  }

  String extractFilename(String imgPath) {
    final slash = imgPath.lastIndexOf('/');
    final dot = imgPath.lastIndexOf('.');
    final start = slash >= 0 ? slash + 1 : 0;
    final end = dot > slash ? dot : imgPath.length;
    return start < end ? imgPath.substring(start, end) : imgPath;
  }

  Future<Uint8List> downloadImage(String imageUrl) async {
    _maybeReprobeImageDomains();
    await Directory(cacheDirectory).create(recursive: true);
    final cacheFile = File('$cacheDirectory/${_md5(imageUrl)}');
    if (await cacheFile.exists()) {
      try {
        final cached = await cacheFile.readAsBytes();
        if (_isImageBytes(cached)) return cached;
        await cacheFile.delete();
      } catch (_) {}
    }
    final original = Uri.parse(imageUrl);
    final current = original.host;
    final domains = <String>[
      current,
      ..._imageDomainsInOrder().where((domain) => domain != current),
    ].take(3).toList();
    Object? lastError;
    for (var i = 0; i < domains.length; i++) {
      final domain = domains[i];
      final uri = original.replace(scheme: 'https', host: domain);
      try {
        final request = await _imageClient
            .getUrl(uri)
            .timeout(const Duration(seconds: 10));
        request.headers.set(
          HttpHeaders.acceptHeader,
          'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
        );
        request.headers.set('X-Requested-With', 'com.JMComic3.app');
        request.headers.set(
          HttpHeaders.acceptLanguageHeader,
          'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
        );
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(
          HttpHeaders.refererHeader,
          'https://$_currentApiDomain/',
        );
        _applyCookies(request);
        final response = await request.close().timeout(
          const Duration(seconds: 25),
        );
        _storeCookies(response);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('HTTP ${response.statusCode}', uri: uri);
        }
        final builder = await response
            .timeout(const Duration(seconds: 25))
            .fold<BytesBuilder>(
              BytesBuilder(copy: false),
              (builder, chunk) => builder..add(chunk),
            );
        final bytes = builder.takeBytes();
        if (!_isImageBytes(bytes)) {
          throw Exception('非图片响应 (${bytes.length} bytes)');
        }
        await cacheFile.writeAsBytes(bytes);
        if (i > 0) {
          _fastImageDomain = domain;
          _log('图片域名切换成功，已更新首选域名: $domain');
        }
        _cacheSaveCount++;
        if (_cacheSaveCount >= 50) {
          _cacheSaveCount = 0;
          unawaited(_maintainImageCache());
        }
        return bytes;
      } catch (e) {
        lastError = e;
        _log('图片下载失败 (域名: $domain): $e，尝试切换域名...');
      }
    }
    throw Exception('图片下载失败: $lastError');
  }

  static bool _isImageBytes(Uint8List bytes) {
    if (bytes.length < 12) return false;
    if (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) return true;
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      return true;
    }
    return bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
  }

  Future<void> _maintainImageCache() async {
    try {
      final files = await Directory(cacheDirectory)
          .list()
          .where((entity) => entity is File)
          .cast<File>()
          .toList();
      var total = files.fold<int>(0, (sum, file) => sum + file.lengthSync());
      if (total <= 150 * 1024 * 1024) return;
      files.sort(
        (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()),
      );
      for (final file in files.take(files.length ~/ 4)) {
        total -= await file.length();
        await file.delete();
      }
    } catch (_) {}
  }

  List<String> _imageDomainsInOrder() {
    final fast = _fastImageDomain;
    return fast == null
        ? List.unmodifiable(_imageDomains)
        : <String>[fast, ..._imageDomains.where((d) => d != fast)];
  }

  List<DomainLatency> getImageDomainLatencies() {
    final result = _imageDomains
        .map(
          (domain) => DomainLatency(
            domain: domain,
            latencyMs: _probeResults[domain] ?? -1,
          ),
        )
        .toList();
    result.sort((a, b) {
      if (a.latencyMs <= 0 && b.latencyMs > 0) return 1;
      if (a.latencyMs > 0 && b.latencyMs <= 0) return -1;
      return a.latencyMs.compareTo(b.latencyMs);
    });
    return result;
  }

  String? getPreferredImageDomain() =>
      _fastImageDomain ?? _imageDomains.firstOrNull;

  void setPreferredImageDomain(String domain) {
    if (domain.trim().isEmpty) return;
    if (!_imageDomains.contains(domain)) _imageDomains.add(domain);
    _fastImageDomain = domain;
    _fastImageDomainAt = DateTime.now().millisecondsSinceEpoch;
    _saveProbeToPrefs();
    _log('已手动切换图片域名: $domain');
  }

  Future<void> probeImageDomains() => _probeImageDomains(pruneFailed: false);

  Future<void> refreshDomainList() async {
    _imageDomains
      ..clear()
      ..addAll(_defaultImageDomains);
    _probeResults.clear();
    _fastImageDomainAt = 0;
    await _updateDomains(force: true);
    await _fetchSetting();
    await _probeImageDomains(pruneFailed: true);
  }

  Future<void> ensureImageDomainsProbed() async {
    _restoreProbeFromPrefs();
    if (_needsRestoreValidation) {
      _needsRestoreValidation = false;
      final domain = _fastImageDomain;
      final latency = domain == null
          ? _maxInt
          : await _measureDomainLatency(domain);
      if (latency > 0 && latency < _restoredDomainMaxMs) {
        _fastImageDomainAt = DateTime.now().millisecondsSinceEpoch;
        if (domain != null) _probeResults[domain] = latency;
        _saveProbeToPrefs();
        _log('复用域名校验通过: $domain=${latency}ms');
        return;
      }
      _fastImageDomainAt = 0;
    }
    if (isImageDomainProbeFresh) return;
    final running = _probeFuture;
    if (running != null) return running;
    _log('首次下载前测速图片域名...');
    await _probeImageDomains(pruneFailed: false);
  }

  void _maybeReprobeImageDomains() {
    _restoreProbeFromPrefs();
    if (isImageDomainProbeFresh || _isProbing || _needsRestoreValidation) {
      return;
    }
    unawaited(_probeImageDomains(pruneFailed: false).catchError((_) {}));
  }

  Future<void> _probeImageDomains({required bool pruneFailed}) {
    final running = _probeFuture;
    if (running != null) return running;
    final future = _probeInternal(pruneFailed: pruneFailed);
    _probeFuture = future;
    return future.whenComplete(() {
      if (identical(_probeFuture, future)) _probeFuture = null;
    });
  }

  Future<void> _probeInternal({required bool pruneFailed}) async {
    if (_isProbing) return;
    _isProbing = true;
    onProbeState?.call(true);
    final started = DateTime.now().millisecondsSinceEpoch;
    try {
      final domains = List<String>.from(_imageDomains);
      await Future.wait(
        domains.map((domain) async {
          var best = _maxInt;
          for (var sample = 0; sample < 2; sample++) {
            final latency = await _measureDomainLatency(domain);
            if (latency < best) best = latency;
            if (best > 0 && best <= 1500) break;
          }
          if (best > 0 && best < _maxInt) {
            _probeResults[domain] = best;
          } else {
            _probeResults.remove(domain);
          }
        }),
      ).timeout(const Duration(seconds: 8));
      final sorted = getImageDomainLatencies()
          .where((entry) => entry.latencyMs > 0)
          .toList();
      if (pruneFailed) {
        final alive = sorted.map((entry) => entry.domain).toSet();
        _imageDomains.removeWhere((domain) => !alive.contains(domain));
        if (_imageDomains.isEmpty) _imageDomains.addAll(_defaultImageDomains);
      }
      if (sorted.isNotEmpty) {
        final fast = sorted.firstWhere(
          (entry) => entry.latencyMs < _restoredDomainMaxMs,
          orElse: () => sorted.first,
        );
        _fastImageDomain = fast.domain;
        _fastImageDomainAt = DateTime.now().millisecondsSinceEpoch;
        _saveProbeToPrefs();
        _log(
          '图片域名测速完成: ${sorted.map((e) => '${e.domain}=${e.latencyMs}ms').join(', ')}',
        );
        _log('最快: ${fast.domain}');
      } else {
        _log('图片域名测速失败：全部域名超时，保持当前线路');
      }
    } catch (e) {
      _log('图片域名测速未完成: $e');
    } finally {
      _isProbing = false;
      onProbeState?.call(false);
      _log('测速耗时 ${DateTime.now().millisecondsSinceEpoch - started}ms');
    }
  }

  Future<int> _measureDomainLatency(String domain) async {
    final start = DateTime.now().millisecondsSinceEpoch;
    try {
      final uri = Uri.https(domain, '/media/albums/1461140.jpg');
      final request = await _probeClient
          .getUrl(uri)
          .timeout(const Duration(seconds: 4));
      request.headers.set(
        HttpHeaders.acceptHeader,
        'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
      );
      request.headers.set('X-Requested-With', 'com.JMComic3.app');
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(
        HttpHeaders.refererHeader,
        'https://$_currentApiDomain/',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 4),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return _maxInt;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 4))) {
        builder.add(chunk);
        if (builder.length >= 12) break;
      }
      final bytes = builder.takeBytes();
      if (bytes.length >= 12 && _isImageBytes(bytes)) {
        return DateTime.now().millisecondsSinceEpoch - start;
      }
    } catch (_) {}
    return _maxInt;
  }

  void _restoreProbeFromPrefs() {
    if (_probeRestored) return;
    _probeRestored = true;
    if (_fastImageDomainAt > 0) return;
    final domain = preferences.getString('fast_image_domain');
    final at = preferences.getInt('fast_image_domain_at') ?? 0;
    if (domain == null ||
        domain.isEmpty ||
        at <= 0 ||
        DateTime.now().millisecondsSinceEpoch - at > _probeTtlMs) {
      return;
    }
    _fastImageDomain = domain;
    _fastImageDomainAt = at;
    _needsRestoreValidation = true;
    final latency = preferences.getInt('fast_image_domain_ms') ?? -1;
    if (latency > 0) _probeResults[domain] = latency;
    _log('复用上次测速结果: $domain');
  }

  void _saveProbeToPrefs() {
    final domain = _fastImageDomain;
    if (domain == null) return;
    unawaited(preferences.setString('fast_image_domain', domain));
    unawaited(preferences.setInt('fast_image_domain_at', _fastImageDomainAt));
    unawaited(
      preferences.setInt('fast_image_domain_ms', _probeResults[domain] ?? -1),
    );
  }

  static int naturalCompareImageNames(String a, String b) {
    String baseName(String path) {
      final file = path.split('/').last;
      final dot = file.lastIndexOf('.');
      return dot > 0 ? file.substring(0, dot) : file;
    }

    final left = baseName(a);
    final right = baseName(b);
    var i = 0;
    var j = 0;
    while (i < left.length && j < right.length) {
      final ca = left.codeUnitAt(i);
      final cb = right.codeUnitAt(j);
      final digitA = ca >= 48 && ca <= 57;
      final digitB = cb >= 48 && cb <= 57;
      if (digitA && digitB) {
        var numberA = 0;
        var numberB = 0;
        while (i < left.length &&
            left.codeUnitAt(i) >= 48 &&
            left.codeUnitAt(i) <= 57) {
          numberA = numberA * 10 + left.codeUnitAt(i) - 48;
          i++;
        }
        while (j < right.length &&
            right.codeUnitAt(j) >= 48 &&
            right.codeUnitAt(j) <= 57) {
          numberB = numberB * 10 + right.codeUnitAt(j) - 48;
          j++;
        }
        if (numberA != numberB) return numberA.compareTo(numberB);
      } else {
        if (ca != cb) return ca.compareTo(cb);
        i++;
        j++;
      }
    }
    return left.length.compareTo(right.length);
  }

  static int compareEpisodes(Episode a, Episode b) {
    final sortA = a.index.trim();
    final sortB = b.index.trim();
    final numberA = double.tryParse(sortA);
    final numberB = double.tryParse(sortB);
    if (numberA != null && numberB != null) {
      final compared = numberA.compareTo(numberB);
      if (compared != 0) return compared;
    } else if (numberA != null) {
      return -1;
    } else if (numberB != null) {
      return 1;
    }
    int? titleNumber(String value) =>
        int.tryParse(RegExp(r'\d+').firstMatch(value)?.group(0) ?? '');
    final titleA = titleNumber(a.title);
    final titleB = titleNumber(b.title);
    if (titleA != null && titleB != null) {
      final compared = titleA.compareTo(titleB);
      if (compared != 0) return compared;
    } else if (titleA != null) {
      return -1;
    } else if (titleB != null) {
      return 1;
    }
    final natural = naturalCompareImageNames('$sortA.jpg', '$sortB.jpg');
    return natural != 0 ? natural : a.photoId.compareTo(b.photoId);
  }

  void dispose() {
    _apiClient.close(force: true);
    _loginClient.close(force: true);
    _imageClient.close(force: true);
    _probeClient.close(force: true);
    _domainClient.close(force: true);
  }
}
