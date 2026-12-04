import 'dart:convert';

import 'package:http/http.dart' as http;

import 'domain.dart';

class DavAccount {
  DavAccount({
    required String directory,
    required this.user,
    required this.password,
  }) : directory = _normalize(directory) {
    if (user.isEmpty || user.contains(':') || password.isEmpty) {
      throw const FormatException('请填写 WebDAV 用户名和密码');
    }
  }

  final Uri directory;
  final String user, password;

  static Uri _normalize(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('请输入 HTTPS 的 WebDAV 文件夹地址');
    }
    return uri.replace(
      path: uri.path.endsWith('/') ? uri.path : '${uri.path}/',
    );
  }

  Uri get document => directory.resolve('home-recipes-v1.json');
  String get identity => jsonEncode([directory.toString(), user]);

  factory DavAccount.fromJson(Json value) => DavAccount(
    directory: value['directory'] as String,
    user: value['user'] as String,
    password: value['password'] as String,
  );

  Json toJson() => {
    'directory': directory.toString(),
    'user': user,
    'password': password,
  };
}

class DavException implements Exception {
  const DavException(this.message);
  final String message;
  @override
  String toString() => message;
}

class DavSync {
  DavSync(this._client);
  final http.Client _client;

  Future<http.Response> _request(
    DavAccount account,
    String method,
    Uri url, {
    String? match,
    bool create = false,
    String? content,
  }) async {
    final request = http.Request(method, url)..followRedirects = false;
    request.headers['Authorization'] =
        'Basic ${base64Encode(utf8.encode('${account.user}:${account.password}'))}';
    if (method == 'GET') request.headers['Cache-Control'] = 'no-cache';
    if (match != null) request.headers['If-Match'] = match;
    if (create) request.headers['If-None-Match'] = '*';
    if (content != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(content);
    }
    http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const DavException('无法连接 WebDAV。请检查网络与地址，浏览器还需要服务器允许跨域访问。');
    }
    switch (response.statusCode) {
      case 401:
        throw const DavException('WebDAV 登录失败，请检查用户名或应用密码。');
      case 403:
        throw const DavException('WebDAV 拒绝访问，请检查文件夹和读写权限。');
    }
    return response;
  }

  String _etag(http.Response response) {
    final value = response.headers['etag']?.trim();
    if (value == null || !RegExp(r'^"[^"\r\n]*"$').hasMatch(value)) {
      throw const DavException('无法读取 WebDAV 的强 ETag。请检查服务器是否返回 ETag 并允许浏览器读取。');
    }
    return value;
  }

  bool _success(http.Response response) =>
      response.statusCode >= 200 && response.statusCode < 300;

  Future<void> probe(DavAccount account) async {
    final url = account.directory.resolve('home-recipes-check-${newId()}.json');
    final initial = await _request(
      account,
      'PUT',
      url,
      create: true,
      content: '{"connectionTest":1}',
    );
    if (!_success(initial)) {
      throw DavException('无法写入测试文件。请确认文件夹已存在（HTTP ${initial.statusCode}）。');
    }
    try {
      final read = await _request(account, 'GET', url);
      if (read.statusCode != 200) throw const DavException('测试文件写入后无法读取。');
      final original = _etag(read);
      final rejected = await _request(
        account,
        'PUT',
        url,
        match: '"${newId()}"',
        content: '{}',
      );
      if (rejected.statusCode != 412) {
        throw const DavException('此 WebDAV 未拒绝过期版本写入，无法安全同步。');
      }
      final replaced = await _request(
        account,
        'PUT',
        url,
        match: original,
        content: '{"connectionTest":2}',
      );
      if (!_success(replaced)) {
        throw const DavException('此 WebDAV 不支持版本匹配后的写入。');
      }
      final duplicate = await _request(
        account,
        'PUT',
        url,
        create: true,
        content: '{}',
      );
      if (duplicate.statusCode != 412) {
        throw const DavException('此 WebDAV 未拒绝重复创建，无法安全同步。');
      }
    } finally {
      final deleted = await _request(account, 'DELETE', url);
      if (!_success(deleted) && deleted.statusCode != 404) {
        throw const DavException('无法清理连接测试文件，请检查 WebDAV 的删除权限。');
      }
    }
  }

  Future<Snapshot> exchange({
    required DavAccount account,
    required Snapshot base,
    required Snapshot local,
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final read = await _request(account, 'GET', account.document);
      if (read.statusCode == 404) {
        if (local.records.isEmpty) return local;
        final create = await _request(
          account,
          'PUT',
          account.document,
          create: true,
          content: jsonEncode(local.toJson()),
        );
        if (create.statusCode == 412) continue;
        if (_success(create)) return local;
        throw DavException('无法创建同步文件（HTTP ${create.statusCode}）。');
      }
      if (read.statusCode != 200) {
        throw DavException('无法读取同步文件（HTTP ${read.statusCode}）。');
      }
      final version = _etag(read);
      Snapshot remote;
      try {
        remote = Snapshot.fromJson(
          jsonDecode(utf8.decode(read.bodyBytes)) as Json,
        );
      } catch (_) {
        throw const DavException('远端菜谱文件无法读取或来自更新的版本，请检查文件后重试。');
      }
      final merged = mergeSnapshots(base: base, local: local, remote: remote);
      if (merged.sameRevisions(remote)) return remote;
      final write = await _request(
        account,
        'PUT',
        account.document,
        match: version,
        content: jsonEncode(merged.toJson()),
      );
      if (write.statusCode == 412) continue;
      if (_success(write)) return merged;
      throw DavException('无法保存同步文件（HTTP ${write.statusCode}）。');
    }
    throw const DavException('另一台设备正在更新，请稍后再同步。');
  }
}
