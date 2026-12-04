import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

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
  bool get isNutstore => directory.host.toLowerCase() == 'dav.jianguoyun.com';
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
  const DavException(this.message, {this.diagnostics = const []});
  final String message;
  final List<String> diagnostics;
  @override
  String toString() => message;
}

class _DavTag {
  _DavTag(this.value, this.kind);

  factory _DavTag.read(String? header, DavAccount account) {
    final value = header?.trim();
    if (value == null || value.isEmpty) return _DavTag(null, '缺失或不可见');
    if (value.toUpperCase().startsWith('W/')) return _DavTag(null, '弱 ETag');
    if (RegExp(r'^"[^"\x00-\x20\x7f]*"$').hasMatch(value)) {
      return _DavTag(value, '强 ETag');
    }
    if (account.isNutstore &&
        RegExp(r'^[A-Za-z0-9._~:/+=-]{1,200}$').hasMatch(value)) {
      // Nutstore expects its unquoted validator verbatim in If-Match.
      return _DavTag(value, '坚果云无引号 ETag');
    }
    return _DavTag(null, '格式不受支持');
  }

  final String? value;
  final String kind;
}

class DavSync {
  DavSync(this._client);
  final http.Client _client;
  static const _davNamespace = 'DAV:';
  final _verifiedConditionalReads = <String>{};
  DavAccount? _verifiedNutstore;

  Future<http.Response> _request(
    DavAccount account,
    String method,
    Uri url, {
    String? match,
    bool create = false,
    String? content,
    String contentType = 'application/json; charset=utf-8',
    Map<String, String> headers = const {},
    List<String>? diagnostics,
    String? operation,
  }) async {
    final request = http.Request(method, url)..followRedirects = false;
    request.headers['Authorization'] =
        'Basic ${base64Encode(utf8.encode('${account.user}:${account.password}'))}';
    if (method == 'GET') request.headers['Cache-Control'] = 'no-cache';
    request.headers.addAll(headers);
    if (match != null) request.headers['If-Match'] = match;
    if (create) request.headers['If-None-Match'] = '*';
    if (content != null) {
      request.headers['Content-Type'] = contentType;
      request.bodyBytes = utf8.encode(content);
    }
    http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      diagnostics?.add('${operation ?? method}：请求未完成');
      throw const DavException('无法连接 WebDAV。请检查网络与地址，浏览器还需要服务器允许跨域访问。');
    }
    diagnostics?.add(
      '${operation ?? method}：HTTP ${response.statusCode}，ETag ${_DavTag.read(response.headers['etag'], account).kind}',
    );
    switch (response.statusCode) {
      case 401:
        throw const DavException('WebDAV 登录失败，请检查用户名或应用密码。');
      case 403:
        throw const DavException('WebDAV 拒绝访问，请检查文件夹和读写权限。');
    }
    return response;
  }

  Future<_DavTag> _metadata(
    DavAccount account,
    Uri url, {
    List<String>? diagnostics,
  }) async {
    final head = await _metadataRequest(account, 'HEAD', url, diagnostics);
    final header = _DavTag.read(
      head?.statusCode == 200 ? head?.headers['etag'] : null,
      account,
    );
    if (header.value != null && diagnostics == null) return header;

    final props = await _metadataRequest(account, 'PROPFIND', url, diagnostics);
    final property = _DavTag.read(_propertyEtag(url, props), account);
    diagnostics?.add('PROPFIND DAV:getetag：${property.kind}');
    return header.value != null ? header : property;
  }

  Future<http.Response?> _metadataRequest(
    DavAccount account,
    String method,
    Uri url,
    List<String>? diagnostics,
  ) async {
    try {
      if (method == 'HEAD') {
        return await _request(account, method, url, diagnostics: diagnostics);
      }
      return await _request(
        account,
        method,
        url,
        headers: const {'Depth': '0'},
        contentType: 'application/xml; charset=utf-8',
        content: '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:getetag/></d:prop></d:propfind>',
        diagnostics: diagnostics,
      );
    } on DavException {
      return null;
    }
  }

  String? _propertyEtag(Uri url, http.Response? response) {
    if (response == null || response.statusCode != 207) return null;
    try {
      final doc = XmlDocument.parse(utf8.decode(response.bodyBytes));
      for (final item in doc.findAllElements(
        'response',
        namespace: _davNamespace,
      )) {
        final href = item
            .getElement('href', namespace: _davNamespace)
            ?.innerText
            .trim();
        if (href == null) continue;
        final target = url.resolve(href);
        if (target.origin != url.origin ||
            Uri.decodeFull(target.path) != Uri.decodeFull(url.path)) {
          continue;
        }
        for (final status in item.findElements(
          'propstat',
          namespace: _davNamespace,
        )) {
          final result = status
              .getElement('status', namespace: _davNamespace)
              ?.innerText
              .trim();
          if (result == null ||
              !RegExp(r'^HTTP/\S+\s+200(?:\s|$)').hasMatch(result)) {
            continue;
          }
          final values = status.getElement('prop', namespace: _davNamespace);
          final etag = values
              ?.getElement('getetag', namespace: _davNamespace)
              ?.innerText
              .trim();
          if (etag != null) return etag;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<({http.Response response, String tag})?> _readForWrite(
    DavAccount account,
    Uri url,
    http.Response read, {
    _DavTag? metadata,
    List<String>? diagnostics,
  }) async {
    final direct = _DavTag.read(read.headers['etag'], account);
    if (direct.value case final tag?) return (response: read, tag: tag);

    final candidate = (metadata ?? await _metadata(account, url)).value;
    if (candidate == null) {
      throw DavException(
        'GET、HEAD 和 PROPFIND 没有提供可用于并发写入的 ETag（GET ${direct.kind}）。网页端可使用允许这些方法并暴露 ETag 的同源代理。',
      );
    }

    // Bind the downloaded body to this metadata version. A later HEAD alone
    // cannot establish that its tag describes the earlier GET body.
    if (!_verifiedConditionalReads.contains(account.identity)) {
      final random = newId();
      final incorrect = candidate.startsWith('"') ? '"$random"' : random;
      final rejected = await _request(
        account,
        'GET',
        url,
        match: incorrect,
        diagnostics: diagnostics,
        operation: 'GET（错误 If-Match）',
      );
      if (rejected.statusCode != 412) {
        throw const DavException(
          '服务器未拒绝错误的条件 GET，无法用 HEAD 或 PROPFIND 的 ETag 安全关联到文件内容。',
        );
      }
      _verifiedConditionalReads.add(account.identity);
    }

    final current = await _request(
      account,
      'GET',
      url,
      match: candidate,
      diagnostics: diagnostics,
      operation: 'GET（匹配 If-Match）',
    );
    if (current.statusCode == 412 || current.statusCode == 404) return null;
    if (current.statusCode != 200) {
      throw DavException('条件 GET 失败（HTTP ${current.statusCode}）。');
    }
    final returned = _DavTag.read(current.headers['etag'], account).value;
    if (returned != null && returned != candidate) return null;
    return (response: current, tag: candidate);
  }

  bool _success(http.Response response) =>
      response.statusCode >= 200 && response.statusCode < 300;

  Future<List<String>> probe(DavAccount account) async {
    final url = account.directory.resolve('home-recipes-check-${newId()}.json');
    final report = <String>[];
    String? failure;
    bool created = false;
    if (account.isNutstore) _verifiedNutstore = null;
    _verifiedConditionalReads.remove(account.identity);
    try {
      final initial = await _request(
        account,
        'PUT',
        url,
        create: true,
        content: '{"connectionTest":1}',
        diagnostics: report,
        operation: 'PUT（If-None-Match: * 创建）',
      );
      if (!_success(initial)) {
        throw DavException('无法写入测试文件。请确认文件夹已存在（HTTP ${initial.statusCode}）。');
      }
      created = true;
      final read = await _request(account, 'GET', url, diagnostics: report);
      if (read.statusCode != 200) throw const DavException('测试文件写入后无法读取。');
      final metadata = await _metadata(account, url, diagnostics: report);
      final before = await _readForWrite(
        account,
        url,
        read,
        metadata: metadata,
        diagnostics: report,
      );
      if (before == null) throw const DavException('测试文件版本发生变化，请重试。');
      const nextBody = '{"connectionTest":2}';
      final replaced = await _request(
        account,
        'PUT',
        url,
        match: before.tag,
        content: nextBody,
        diagnostics: report,
        operation: 'PUT（匹配 If-Match）',
      );
      if (!_success(replaced)) {
        throw DavException('服务器拒绝了使用当前 ETag 的写入（HTTP ${replaced.statusCode}）。');
      }
      final updated = await _request(
        account,
        'GET',
        url,
        diagnostics: report,
        operation: 'GET（写入后）',
      );
      if (updated.statusCode != 200) {
        throw DavException('写入后无法重新读取测试文件（HTTP ${updated.statusCode}）。');
      }
      final after = await _readForWrite(
        account,
        url,
        updated,
        diagnostics: report,
      );
      if (after == null ||
          utf8.decode(after.response.bodyBytes, allowMalformed: true) !=
              nextBody ||
          after.tag == before.tag) {
        throw const DavException('写入后未观察到新内容和新版本，无法安全同步。');
      }
      final rejected = await _request(
        account,
        'PUT',
        url,
        match: before.tag,
        content: '{}',
        diagnostics: report,
        operation: 'PUT（已过期的 If-Match）',
      );
      if (rejected.statusCode != 412) {
        throw const DavException('此 WebDAV 未拒绝过期版本写入，无法安全同步。');
      }
      final duplicate = await _request(
        account,
        'PUT',
        url,
        create: true,
        content: '{}',
        diagnostics: report,
        operation: 'PUT（重复创建测试）',
      );
      if (duplicate.statusCode != 412) {
        throw const DavException('此 WebDAV 未拒绝重复创建，无法安全同步。');
      }
      final checked = await _request(
        account,
        'GET',
        url,
        diagnostics: report,
        operation: 'GET（拒绝写入后验证）',
      );
      if (checked.statusCode != 200 ||
          utf8.decode(checked.bodyBytes, allowMalformed: true) != nextBody) {
        throw const DavException('条件写入被拒绝后仍观察到文件内容变化，无法安全同步。');
      }
    } on DavException catch (error) {
      failure = error.message;
    } finally {
      if (created) {
        try {
          final deleted = await _request(
            account,
            'DELETE',
            url,
            diagnostics: report,
          );
          if (!_success(deleted) && deleted.statusCode != 404) {
            failure ??= '无法清理连接测试文件，请检查 WebDAV 的删除权限。';
          }
        } on DavException {
          failure ??= '无法清理连接测试文件，请检查 WebDAV 的删除权限。';
        }
      }
    }
    if (failure != null) {
      _verifiedConditionalReads.remove(account.identity);
      throw DavException(failure, diagnostics: report);
    }
    if (account.isNutstore) _verifiedNutstore = account;
    return report;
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
        if (account.isNutstore && !identical(_verifiedNutstore, account)) {
          await probe(account);
          continue;
        }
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
      var remote = _snapshot(read);
      var merged = mergeSnapshots(base: base, local: local, remote: remote);
      if (merged.sameRevisions(remote)) return remote;
      if (account.isNutstore && !identical(_verifiedNutstore, account)) {
        await probe(account);
        continue;
      }
      final bound = await _readForWrite(account, account.document, read);
      if (bound == null) continue;
      if (!identical(bound.response, read)) {
        remote = _snapshot(bound.response);
        merged = mergeSnapshots(base: base, local: local, remote: remote);
      }
      if (merged.sameRevisions(remote)) return remote;
      final write = await _request(
        account,
        'PUT',
        account.document,
        match: bound.tag,
        content: jsonEncode(merged.toJson()),
      );
      if (write.statusCode == 412) continue;
      if (_success(write)) return merged;
      throw DavException('无法保存同步文件（HTTP ${write.statusCode}）。');
    }
    throw const DavException('另一台设备正在更新，请稍后再同步。');
  }

  Snapshot _snapshot(http.Response response) {
    try {
      return Snapshot.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Json,
      );
    } catch (_) {
      throw const DavException('远端菜谱文件无法读取或来自更新的版本，请检查文件后重试。');
    }
  }
}
