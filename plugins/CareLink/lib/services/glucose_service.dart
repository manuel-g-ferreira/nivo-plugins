import 'package:carelink_plugin/carelink_exception.dart';
import 'package:carelink_plugin/mappers/glucose_mapper.dart';
import 'package:carelink_plugin/services/auth_service.dart';
import 'package:carelink_plugin/token_store.dart';
import 'package:carelink_plugin/transport/carelink_http.dart';
import 'package:nivo_plugins/protocol_dtos.dart';
import 'package:nivo_plugins/protocol_reading.dart';

class GlucoseService {
  GlucoseService(
    this._http, {
    required this.tokens,
    required this.seed,
    required this.baseUrlCumulus,
    required this.username,
    required this.role,
    this.patientId,
    TokenStore? store,
  }) : _store = store ?? TokenStore();

  final CareLinkHttp _http;
  final CareLinkTokens tokens;
  final String seed;
  final String baseUrlCumulus;
  final String username;
  final String role;
  final String? patientId;
  final TokenStore _store;

  _CachedFetch? _cache;
  static const _cacheTtl = Duration(seconds: 30);

  Future<Map<String, dynamic>> currentReading({required int hours}) async =>
      (await fetchReadings(hours: hours)).current;

  Future<List<Map<String, dynamic>>> history({required int hours}) async =>
      (await fetchReadings(hours: hours)).history;

  Future<FetchReadingsResult> fetchReadings({
    required int hours,
    DateTime? historySince,
  }) async {
    final clamped = hours.clamp(1, 24);
    final now = DateTime.now();
    final cached = _cache;
    if (cached != null &&
        cached.hours == clamped &&
        historySince == null &&
        now.difference(cached.fetchedAt) < _cacheTtl) {
      return cached.result;
    }

    final patientData = await _fetchPatientData();
    var result = GlucoseMapper.snapshotFromPatientData(
      patientData,
      hours: clamped,
    );
    if (historySince != null) {
      result = FetchReadingsResult(
        current: result.current,
        history: ProtocolReading.filterStrictlyAfter(
          result.history,
          historySince,
        ),
      );
    } else {
      _cache = _CachedFetch(result: result, hours: clamped, fetchedAt: now);
    }
    return result;
  }

  Future<Map<String, dynamic>> _fetchPatientData() async {
    if (tokens.secondsToExpiry() < 600) {
      await tokens.refresh(_http, store: _store, seed: seed);
    }
    dynamic data;
    try {
      data = await _post();
    } on CareLinkException catch (e) {
      if (!e.isAuthError) {
        rethrow;
      }
      await tokens.refresh(_http, store: _store, seed: seed);
      data = await _post();
    }
    final patientData = data is Map<String, dynamic> ? data['patientData'] : null;
    if (patientData is! Map<String, dynamic>) {
      throw CareLinkException('CareLink returned no patient data');
    }
    return patientData;
  }

  Future<dynamic> _post() {
    return _http.postJson(
      '$baseUrlCumulus/display/message',
      {
        'username': username,
        if (AuthService.isCarePartner(role)) ...{
          'role': 'carepartner',
          'patientId': patientId,
        } else
          'role': 'patient',
      },
      accessToken: tokens.accessToken,
      magIdentifier: tokens.magIdentifier,
    );
  }
}

class _CachedFetch {
  const _CachedFetch({
    required this.result,
    required this.hours,
    required this.fetchedAt,
  });

  final FetchReadingsResult result;
  final int hours;
  final DateTime fetchedAt;
}
