import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

class AppUpdates extends ChangeNotifier {
  static const _repo = String.fromEnvironment('GITHUB_REPO');
  static const _build = int.fromEnvironment('APP_BUILD', defaultValue: 5);
  static const version = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '0.3.1',
  );
  static const _installer = MethodChannel(
    'app.homekitchen.home_recipes/updates',
  );
  final _client = http.Client();
  bool checking = false;
  bool installing = false;
  bool checked = false;
  bool _closed = false;
  String? error;
  String? nextVersion;
  String? _digest;
  DateTime? _lastCheck;
  bool get available => nextVersion != null;
  bool get configured => kIsWeb || _repo.isNotEmpty;

  String get _latestBase =>
      'https://github.com/$_repo/releases/latest/download';

  Future<void> check({bool automatic = false}) async {
    final now = DateTime.now();
    final last = _lastCheck;
    if (_closed ||
        !configured ||
        checking ||
        installing ||
        (automatic &&
            (kDebugMode ||
                (last != null &&
                    now.difference(last) < const Duration(minutes: 15))))) {
      return;
    }
    _lastCheck = now;
    checking = true;
    error = null;
    _notify();
    try {
      final url = kIsWeb
          ? Uri.base
                .resolve('version.json')
                .replace(
                  queryParameters: {
                    'check': '${DateTime.now().millisecondsSinceEpoch}',
                  },
                )
          : Uri.parse('$_latestBase/home-recipes-update.json');
      final response = await _client
          .get(url)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) throw const FormatException();
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final build = int.parse('${data['build_number']}');
      final name = data['version'] as String;
      final digest = data['sha256'] as String?;
      if (build < 1 || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(name)) {
        throw const FormatException();
      }
      if (!kIsWeb && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest ?? '')) {
        throw const FormatException();
      }
      checked = true;
      nextVersion = build > _build ? name : null;
      _digest = available ? digest : null;
    } catch (_) {
      if (!automatic) error = '无法检查更新，请检查网络后重试。';
    } finally {
      checking = false;
      _notify();
    }
  }

  Future<void> install() async {
    if (kIsWeb || _closed || installing || _digest == null) return;
    installing = true;
    error = null;
    _notify();
    try {
      final releaseBase =
          'https://github.com/$_repo/releases/download/v$nextVersion';
      await _installer.invokeMethod<void>('install', {
        'url': '$releaseBase/home-recipes.apk',
        'sha256': _digest,
      });
    } on PlatformException catch (exception) {
      error = exception.message ?? '无法安装更新，请稍后重试。';
    } catch (_) {
      error = '无法安装更新，请稍后重试。';
    } finally {
      installing = false;
      _notify();
    }
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _client.close();
    super.dispose();
  }
}
