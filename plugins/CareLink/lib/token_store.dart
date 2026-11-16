import 'dart:convert';
import 'dart:io';

/// Rotating OAuth tokens for one sign-in, keyed by the seed refresh token.
///
/// CareLink issues a new refresh token on every refresh, and the host only
/// stores the options returned by `authenticate`. The latest tokens are kept
/// in a small file so they survive plugin subprocess restarts.
class TokenStore {
  TokenStore({String? path}) : _file = File(path ?? defaultPath());

  final File _file;

  static String defaultPath() {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.systemTemp.path;
    return '$home${Platform.pathSeparator}.nivo-plugins'
        '${Platform.pathSeparator}carelink-tokens.json';
  }

  Map<String, dynamic> _readAll() {
    try {
      if (!_file.existsSync()) {
        return {};
      }
      final decoded = jsonDecode(_file.readAsStringSync());
      return decoded is Map<String, dynamic> ? decoded : {};
    } on Object {
      return {};
    }
  }

  /// Latest `{accessToken, refreshToken}` saved for [seed], if any.
  Map<String, String>? load(String seed) {
    final entry = _readAll()[seed];
    if (entry is! Map) {
      return null;
    }
    final access = entry['accessToken']?.toString();
    final refresh = entry['refreshToken']?.toString();
    if (access == null || refresh == null) {
      return null;
    }
    return {'accessToken': access, 'refreshToken': refresh};
  }

  void save(String seed, {required String accessToken, required String refreshToken}) {
    try {
      final all = _readAll()
        ..[seed] = {'accessToken': accessToken, 'refreshToken': refreshToken};
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(jsonEncode(all));
      if (!Platform.isWindows) {
        Process.runSync('chmod', ['600', _file.path]);
      }
    } on Object {
      // Best effort: tokens still live in memory for this process.
    }
  }
}
