import 'package:carelink_plugin/carelink_exception.dart';
import 'package:carelink_plugin/mappers/glucose_mapper.dart';
import 'package:carelink_plugin/services/auth_service.dart';
import 'package:carelink_plugin/session_factory.dart';
import 'package:nivo_plugins/plugin_manifest.dart';
import 'package:nivo_plugins/protocol_helpers.dart';

const pluginIdentifier = 'carelink';

abstract final class ProtocolDispatch {
  static Map<String, dynamic> getPluginInfo() {
    return {
      'success': true,
      'identifier': PluginManifest.runtimeIdentifier(fallback: pluginIdentifier),
      'displayName': PluginManifest.runtimeDisplayName(fallback: 'Medtronic CareLink'),
      'version': PluginManifest.runtimeVersion(fallback: '1.0.0'),
      'author': PluginManifest.runtimeAuthor(fallback: 'Nivo'),
      'requiresLogin': true,
      'iconName': 'carelink',
      'capabilities': {
        'supportsMultipleDataSources': false,
        'supportsHistory': true,
        'maxHistoryHours': 24,
        'supportsSpecialValues': true,
        'requiresRegionSelection': false,
        'supportsCombinedFetch': true,
        'authKind': 'emailPassword',
        'apiVersion': '1',
      },
      'signIn': signInSchema,
    };
  }

  /// Sign-in form; [webLoginUrls] is filled by [getPluginInfoAsync].
  static Map<String, dynamic> signInSchema = _buildSignIn(const {});

  static Map<String, dynamic> _buildSignIn(Map<String, String> urls) {
    return {
      'hint':
          'CareLink sign-in uses a captcha, so it happens in your browser. '
          'Pick your region, press "Open CareLink sign-in", log in with your '
          'Care Partner (or patient) account, then paste the address your '
          'browser ends up on (it starts with com.medtronic.carepartner:/sso).',
      'fields': [
        {
          'key': 'region',
          'type': 'select',
          'label': 'Region',
          'options': [
            {'value': 'eu', 'label': 'Europe / Rest of world'},
            {'value': 'us', 'label': 'United States'},
          ],
        },
        {
          'key': 'authCode',
          'type': 'webLogin',
          'label': 'Address after sign-in',
          'webLogin': {
            'urlsBy': 'region',
            'urls': urls,
            'buttonLabel': 'Open CareLink sign-in',
            // Apps with an embedded browser stop here and fill the field.
            'redirectPrefix': 'com.medtronic.carepartner:/sso',
          },
        },
        {
          'key': 'password',
          'type': 'secret',
          'label': 'Or paste logindata.json (optional)',
        },
      ],
    };
  }

  /// Resolves the browser-login URLs (network, best effort) once.
  static Future<Map<String, dynamic>> getPluginInfoAsync() async {
    if (_urls == null) {
      final urls = <String, String>{};
      final auth = AuthService(SessionFactory.http, store: SessionFactory.store);
      for (final region in const ['eu', 'us']) {
        try {
          urls[region] = await auth.authorizeUrl(region);
        } on Object {
          // Left out; the host offers a retry of the probe.
        }
      }
      if (urls.length == 2) {
        _urls = urls;
      }
      signInSchema = _buildSignIn(urls);
    }
    return getPluginInfo();
  }

  static Map<String, String>? _urls;

  static Future<Map<String, dynamic>> dispatch(
    Map<String, dynamic> request,
  ) async {
    return switch (request['command'] as String?) {
      'getPluginInfo' => getPluginInfoAsync(),
      'authenticate' => _authenticate(request),
      'getDataSources' => _getDataSources(),
      'getCurrentReading' => _getCurrentReading(request),
      'getHistory' => _getHistory(request),
      'fetchReadings' => _fetchReadings(request),
      _ => ProtocolHelpers.unknownCommand(),
    };
  }

  static Future<Map<String, dynamic>> _authenticate(
    Map<String, dynamic> request,
  ) async {
    final loginData = request['password'] as String? ?? '';
    final options = SessionFactory.optionsMap(request['options']);
    try {
      final result = await AuthService(
        SessionFactory.http,
        store: SessionFactory.store,
      ).authenticate(
        loginData: loginData,
        authCode: options['authCode'] ?? '',
        region: options['region'] ?? 'eu',
      );
      return result.toAuthenticateResponse();
    } on CareLinkException catch (e) {
      return {'success': false, 'error': e.message};
    }
  }

  static Map<String, dynamic> _getDataSources() {
    return {
      'success': true,
      'dataSources': [
        {
          'id': GlucoseMapper.defaultDataSourceId,
          'name': 'Medtronic CareLink',
        },
      ],
    };
  }

  static Future<Map<String, dynamic>> _getCurrentReading(
    Map<String, dynamic> request,
  ) async {
    final service = SessionFactory.glucoseServiceFromRequest(request);
    if (service == null) {
      return ProtocolHelpers.notAuthenticated();
    }
    final hours = ProtocolHelpers.historyHours(request);
    try {
      final reading = await service.currentReading(hours: hours);
      return {'success': true, ...reading};
    } on CareLinkException catch (e) {
      return {'success': false, 'error': e.message};
    }
  }

  static Future<Map<String, dynamic>> _getHistory(
    Map<String, dynamic> request,
  ) async {
    final service = SessionFactory.glucoseServiceFromRequest(request);
    if (service == null) {
      return ProtocolHelpers.notAuthenticated();
    }
    final hours = ProtocolHelpers.historyHours(request);
    try {
      final readings = await service.history(hours: hours);
      return {'success': true, 'readings': readings};
    } on CareLinkException catch (e) {
      return {'success': false, 'error': e.message};
    }
  }

  static Future<Map<String, dynamic>> _fetchReadings(
    Map<String, dynamic> request,
  ) async {
    final service = SessionFactory.glucoseServiceFromRequest(request);
    if (service == null) {
      return ProtocolHelpers.notAuthenticated();
    }
    final hours = ProtocolHelpers.historyHours(request);
    final historySince = ProtocolHelpers.historySince(request);
    try {
      final snapshot = await service.fetchReadings(
        hours: hours,
        historySince: historySince,
      );
      return snapshot.toFetchReadingsResponse();
    } on CareLinkException catch (e) {
      return {'success': false, 'error': e.message};
    }
  }
}
