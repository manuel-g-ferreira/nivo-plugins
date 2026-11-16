import 'dart:convert';

import 'package:carelink_plugin/mappers/glucose_mapper.dart';
import 'package:carelink_plugin/services/auth_service.dart';
import 'package:test/test.dart';

void main() {
  String iso(Duration ago) =>
      DateTime.now().toUtc().subtract(ago).toIso8601String();

  test('maps patientData to current and history', () {
    final result = GlucoseMapper.snapshotFromPatientData({
      'lastSG': {'sg': 120, 'datetime': iso(const Duration(minutes: 2))},
      'lastSGTrend': 'UP',
      'sgs': [
        {'sg': 110, 'datetime': iso(const Duration(minutes: 12))},
        {'sg': 0, 'datetime': iso(const Duration(minutes: 7))},
        {'sg': 115, 'datetime': iso(const Duration(minutes: 7, seconds: 1))},
      ],
    }, hours: 3);
    expect(result.current['value'], 120);
    expect(result.current['trend'], 'singleUp');
    expect(result.history.length, 3);
    expect(result.history.last['value'], 120);
  });

  test('maps low/high and trends', () {
    final low = GlucoseMapper.toProtocolReading({
      'sg': 39,
      'datetime': '2026-05-30T12:00:00.000Z',
    }, trend: 'DOWN_DOUBLE');
    expect(low!['specialValue'], 'LO');
    expect(low['trend'], 'doubleDown');
    expect(GlucoseMapper.mapTrend('UP_TRIPLE'), 'doubleUp');
    expect(GlucoseMapper.mapTrend(null), 'notComputable');
  });

  test('zone-less timestamps are patient-local, offset from server epoch', () {
    // Local 14:06:16 while the server says 13:06:18Z: UTC+1 (summer time).
    final data = {
      'lastConduitDateTime': '2026-07-01T14:06:16',
      'lastConduitUpdateServerDateTime':
          DateTime.utc(2026, 7, 1, 13, 6, 18).millisecondsSinceEpoch,
    };
    final offset = GlucoseMapper.localOffset(data);
    expect(offset, const Duration(hours: 1));
    expect(
      GlucoseMapper.parseTimestamp('2026-07-01T14:05:01', offset: offset),
      DateTime.utc(2026, 7, 1, 13, 5, 1),
    );
    expect(GlucoseMapper.localOffset({}), Duration.zero);
  });

  test('reads the current `timestamp` field', () {
    final reading = GlucoseMapper.toProtocolReading({
      'sg': 68,
      'timestamp': '2026-11-16T00:05:01',
    }, trend: 'NONE');
    expect(reading!['value'], 68);
    expect(reading['timestamp'], '2026-11-16T00:05:01.000Z');
  });

  test('decodes JWT payload', () {
    String b64(Object o) =>
        base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    final token = '${b64({'alg': 'none'})}.${b64({'exp': 5})}.sig';
    expect(AuthService.decodeJwtPayload(token)!['exp'], 5);
    expect(AuthService.decodeJwtPayload('garbage'), isNull);
  });

  test('extracts the auth code from a pasted redirect', () {
    expect(
      AuthService.extractCode(
        'com.medtronic.carepartner:/sso?code=abc-123_X&state=zz',
      ),
      'abc-123_X',
    );
    expect(AuthService.extractCode('code=abc'), 'abc');
    expect(AuthService.extractCode('abcDEF123'), 'abcDEF123');
    expect(AuthService.extractCode('not a code'), isNull);
    expect(AuthService.extractCode('  '), isNull);
  });
}
