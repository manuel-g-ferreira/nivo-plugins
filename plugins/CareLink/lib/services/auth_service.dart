import 'dart:convert';

import 'package:carelink_plugin/carelink_exception.dart';
import 'package:carelink_plugin/mappers/glucose_mapper.dart';
import 'package:carelink_plugin/token_store.dart';
import 'package:carelink_plugin/transport/carelink_http.dart';
import 'package:nivo_plugins/protocol_dtos.dart';

const careLinkDiscoveryUrl =
    'https://clcloud.minimed.eu/connect/carepartner/v13/discover/android/3.6';

/// OAuth tokens plus the endpoints needed to use them.
class CareLinkTokens {
  CareLinkTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.clientId,
    required this.tokenUrl,
    this.clientSecret,
    this.magIdentifier,
  });

  String accessToken;
  String refreshToken;
  final String clientId;
  final String tokenUrl;
  final String? clientSecret;
  final String? magIdentifier;

  /// Seconds until the access token expires (negative if expired).
  int secondsToExpiry() {
    final exp = AuthService.decodeJwtPayload(accessToken)?['exp'];
    if (exp is! num) {
      return -1;
    }
    return exp.toInt() - DateTime.now().millisecondsSinceEpoch ~/ 1000;
  }

  Future<void> refresh(CareLinkHttp http, {TokenStore? store, String? seed}) async {
    final Map<String, dynamic> data;
    try {
      data = await http.postForm(
        tokenUrl,
        {
          'refresh_token': refreshToken,
          'client_id': clientId,
          'grant_type': 'refresh_token',
          if (clientSecret != null && clientSecret!.isNotEmpty)
            'client_secret': clientSecret!,
        },
        magIdentifier: magIdentifier,
      );
    } on CareLinkException catch (e) {
      throw CareLinkException(
        'CareLink session expired — paste fresh login data (${e.message})',
        statusCode: e.statusCode,
      );
    }
    final access = data['access_token'] as String?;
    final refresh = data['refresh_token'] as String?;
    if (access == null || refresh == null) {
      throw CareLinkException('CareLink did not return refreshed tokens');
    }
    accessToken = access;
    refreshToken = refresh;
    if (store != null && seed != null) {
      store.save(seed, accessToken: access, refreshToken: refresh);
    }
  }
}

class AuthService {
  AuthService(this._http, {TokenStore? store}) : _store = store ?? TokenStore();

  final CareLinkHttp _http;
  final TokenStore _store;

  /// Signs in with either:
  /// - [authCode]: the redirect address (or bare code) from the browser login
  ///   for [region] (`eu` / `us`), exchanged for tokens here, or
  /// - [loginData]: the contents of `logindata.json` produced by
  ///   carelink_carepartner_api_login.py (carelink-python-client).
  Future<AuthResult> authenticate({
    String loginData = '',
    String authCode = '',
    String region = 'eu',
  }) async {
    final Map<String, dynamic> login;
    if (authCode.trim().isNotEmpty) {
      login = await exchangeCode(region: region, input: authCode);
    } else {
      try {
        final decoded = jsonDecode(loginData.trim());
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('not an object');
        }
        login = decoded;
      } on FormatException {
        throw CareLinkException(
          'Open the CareLink sign-in page, log in, then paste the address '
          'you are redirected to (or paste logindata.json).',
        );
      }
    }
    for (final key in ['access_token', 'refresh_token', 'client_id']) {
      if ((login[key] as String?)?.isNotEmpty != true) {
        throw CareLinkException('logindata.json is missing "$key"');
      }
    }

    final payload = decodeJwtPayload(login['access_token'] as String);
    final details = payload?['token_details'];
    final country = details is Map ? details['country']?.toString() : null;
    final username =
        details is Map ? details['preferred_username']?.toString() : null;
    if (country == null || username == null) {
      throw CareLinkException('Access token is malformed — log in again');
    }

    final config = await discover(country);
    final tokens = CareLinkTokens(
      accessToken: login['access_token'] as String,
      refreshToken: login['refresh_token'] as String,
      clientId: login['client_id'] as String,
      clientSecret: login['client_secret'] as String?,
      magIdentifier: login['mag-identifier'] as String?,
      tokenUrl: config.tokenUrl,
    );
    final seed = tokens.refreshToken;

    Future<dynamic> get(String path) => _http.getJson(
      '${config.baseUrlCareLink}$path',
      accessToken: tokens.accessToken,
      magIdentifier: tokens.magIdentifier,
    );

    Map<String, dynamic> user;
    try {
      if (tokens.secondsToExpiry() < 600) {
        await tokens.refresh(_http, store: _store, seed: seed);
      }
      user = await get('/users/me') as Map<String, dynamic>;
    } on CareLinkException catch (e) {
      if (!e.isAuthError) {
        rethrow;
      }
      await tokens.refresh(_http, store: _store, seed: seed);
      user = await get('/users/me') as Map<String, dynamic>;
    }

    final role = user['role']?.toString() ?? '';
    String? patientId;
    if (isCarePartner(role)) {
      final patients = await get('/links/patients');
      if (patients is List && patients.isNotEmpty && patients.first is Map) {
        patientId = (patients.first as Map)['username']?.toString();
      }
      if (patientId == null || patientId.isEmpty) {
        throw CareLinkException(
          'No linked patient found for this Care Partner account',
        );
      }
    }

    _store.save(
      seed,
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
    );
    return AuthResult(
      authToken: tokens.accessToken,
      userId: username,
      defaultDataSourceId: GlucoseMapper.defaultDataSourceId,
      sessionOptions: {
        'seed': seed,
        'refreshToken': tokens.refreshToken,
        'clientId': tokens.clientId,
        if (tokens.clientSecret != null) 'clientSecret': tokens.clientSecret!,
        if (tokens.magIdentifier != null) 'magIdentifier': tokens.magIdentifier!,
        'tokenUrl': tokens.tokenUrl,
        'baseUrlCareLink': config.baseUrlCareLink,
        'baseUrlCumulus': config.baseUrlCumulus,
        'username': username,
        'role': role,
        'region': region,
        // One-time code is spent; do not keep it with the session.
        'authCode': '',
        if (patientId != null) 'patientId': patientId,
      },
    );
  }

  static bool isCarePartner(String role) =>
      role == 'CARE_PARTNER' || role == 'CARE_PARTNER_OUS';

  /// Resolves API base URLs and the OAuth token URL for the account country.
  Future<CareLinkConfig> discover(String country) async {
    final data = await _http.getJson(careLinkDiscoveryUrl);
    if (data is! Map<String, dynamic>) {
      throw CareLinkException('Unexpected CareLink discovery response');
    }
    String? region;
    for (final entry in (data['supportedCountries'] as List? ?? const [])) {
      if (entry is Map) {
        final match = entry[country.toUpperCase()];
        if (match is Map) {
          region = match['region']?.toString();
          break;
        }
      }
    }
    if (region == null) {
      throw CareLinkException('CareLink does not support country "$country"');
    }
    Map<String, dynamic>? cp;
    for (final entry in (data['CP'] as List? ?? const [])) {
      if (entry is Map<String, dynamic> && entry['region'] == region) {
        cp = entry;
        break;
      }
    }
    final ssoKey = cp?['UseSSOConfiguration']?.toString();
    final ssoUrl = ssoKey == null ? null : cp?[ssoKey]?.toString();
    if (cp == null || ssoUrl == null) {
      throw CareLinkException('No CareLink config for region "$region"');
    }
    final sso = await _http.getJson(ssoUrl) as Map<String, dynamic>;
    final server = sso['server'] as Map<String, dynamic>;
    var base = 'https://${server['hostname']}:${server['port']}/${server['prefix']}';
    if (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final endpoints = sso['system_endpoints'] as Map<String, dynamic>;
    return CareLinkConfig(
      baseUrlCareLink: cp['baseUrlCareLink'] as String,
      baseUrlCumulus: cp['baseUrlCumulus'] as String,
      tokenUrl: '$base${endpoints['token_endpoint_path']}',
    );
  }

  /// Authorize URL for the browser login of [region] (`eu` / `us`).
  Future<String> authorizeUrl(String region) async {
    final sso = await _ssoForRegion(region);
    final client = sso.config['client'] as Map<String, dynamic>;
    final endpoints = sso.config['system_endpoints'] as Map<String, dynamic>;
    return Uri.parse(
      '${sso.baseUrl}${endpoints['authorization_endpoint_path']}',
    ).replace(
      queryParameters: {
        'client_id': client['client_id'] as String,
        'response_type': 'code',
        'scope': client['scope'] as String,
        'redirect_uri': client['redirect_uri'] as String,
        'audience': client['audience'] as String,
      },
    ).toString();
  }

  /// Extracts the authorization code from a pasted redirect address
  /// (`com.medtronic.carepartner:/sso?code=…&state=…`), a `code=…` fragment,
  /// or a bare code.
  static String? extractCode(String input) {
    final text = input.trim();
    if (text.isEmpty) {
      return null;
    }
    final match = RegExp(r'[?&#]?code=([^&#\s]+)').firstMatch(text);
    if (match != null) {
      return Uri.decodeQueryComponent(match.group(1)!);
    }
    return RegExp(r'^[\w\-.~%]+$').hasMatch(text) ? text : null;
  }

  /// Auth0 authorization-code exchange (as `do_login_auth0` in
  /// carelink-python-client). Returns a `logindata.json`-shaped map.
  Future<Map<String, dynamic>> exchangeCode({
    required String region,
    required String input,
  }) async {
    final code = extractCode(input);
    if (code == null) {
      throw CareLinkException(
        'Could not find a sign-in code in what you pasted',
      );
    }
    final sso = await _ssoForRegion(region);
    final client = sso.config['client'] as Map<String, dynamic>;
    final endpoints = sso.config['system_endpoints'] as Map<String, dynamic>;
    final Map<String, dynamic> token;
    try {
      token = await _http.postForm(
        '${sso.baseUrl}${endpoints['token_endpoint_path']}',
        {
          'grant_type': 'authorization_code',
          'client_id': client['client_id'] as String,
          'code': code,
          'redirect_uri': client['redirect_uri'] as String,
        },
      );
    } on CareLinkException catch (e) {
      throw CareLinkException(
        'CareLink rejected the sign-in code (${e.message}). Codes are '
        'single-use — open the sign-in page again.',
        statusCode: e.statusCode,
      );
    }
    return {
      'access_token': token['access_token'],
      'refresh_token': token['refresh_token'],
      'scope': token['scope'],
      'client_id': client['client_id'],
    };
  }

  Future<({Map<String, dynamic> config, String baseUrl})> _ssoForRegion(
    String region,
  ) async {
    final data = await _http.getJson(careLinkDiscoveryUrl);
    final wanted = region.trim().toLowerCase() == 'us' ? 'us' : 'eu';
    Map<String, dynamic>? cp;
    for (final entry in (data is Map ? data['CP'] as List? ?? const [] : const [])) {
      if (entry is Map<String, dynamic> &&
          entry['region']?.toString().toLowerCase() == wanted) {
        cp = entry;
        break;
      }
    }
    final ssoKey = cp?['UseSSOConfiguration']?.toString();
    final ssoUrl = ssoKey == null ? null : cp?[ssoKey]?.toString();
    if (ssoUrl == null) {
      throw CareLinkException('No CareLink config for region "$region"');
    }
    final config = await _http.getJson(ssoUrl) as Map<String, dynamic>;
    final server = config['server'] as Map<String, dynamic>;
    var base =
        'https://${server['hostname']}:${server['port']}/${server['prefix']}';
    if (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return (config: config, baseUrl: base);
  }

  static Map<String, dynamic>? decodeJwtPayload(String token) {
    final parts = token.split('.');
    if (parts.length < 2) {
      return null;
    }
    try {
      final json = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final decoded = jsonDecode(json);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on Object {
      return null;
    }
  }
}

class CareLinkConfig {
  const CareLinkConfig({
    required this.baseUrlCareLink,
    required this.baseUrlCumulus,
    required this.tokenUrl,
  });

  final String baseUrlCareLink;
  final String baseUrlCumulus;
  final String tokenUrl;
}
