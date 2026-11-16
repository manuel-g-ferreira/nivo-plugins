import 'package:carelink_plugin/services/auth_service.dart';
import 'package:carelink_plugin/services/glucose_service.dart';
import 'package:carelink_plugin/token_store.dart';
import 'package:carelink_plugin/transport/carelink_http.dart';
import 'package:nivo_plugins/protocol_helpers.dart';

class SessionFactory {
  static final CareLinkHttp http = CareLinkHttp();
  static final TokenStore store = TokenStore();
  static final Map<String, GlucoseService> _services = {};

  static Map<String, String> optionsMap(Object? raw) =>
      ProtocolHelpers.optionsMap(raw);

  /// Builds (or reuses) a service from the session options saved at sign-in.
  /// Rotated tokens in [TokenStore] win over the ones in the options.
  static GlucoseService? glucoseServiceFromRequest(
    Map<String, dynamic> request,
  ) {
    final options = optionsMap(request['options']);
    final seed = options['seed'];
    final clientId = options['clientId'];
    final tokenUrl = options['tokenUrl'];
    final cumulus = options['baseUrlCumulus'];
    final username = options['username'];
    if (seed == null ||
        clientId == null ||
        tokenUrl == null ||
        cumulus == null ||
        username == null) {
      return null;
    }
    final existing = _services[seed];
    if (existing != null) {
      return existing;
    }
    final saved = store.load(seed);
    final tokens = CareLinkTokens(
      accessToken: saved?['accessToken'] ?? request['authToken'] as String? ?? '',
      refreshToken: saved?['refreshToken'] ?? options['refreshToken'] ?? seed,
      clientId: clientId,
      clientSecret: options['clientSecret'],
      magIdentifier: options['magIdentifier'],
      tokenUrl: tokenUrl,
    );
    if (tokens.accessToken.isEmpty) {
      return null;
    }
    return _services[seed] = GlucoseService(
      http,
      tokens: tokens,
      seed: seed,
      baseUrlCumulus: cumulus,
      username: username,
      role: options['role'] ?? '',
      patientId: options['patientId'],
      store: store,
    );
  }
}
