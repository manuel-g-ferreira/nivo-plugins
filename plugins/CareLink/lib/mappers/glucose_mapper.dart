import 'package:nivo_plugins/protocol_dtos.dart';
import 'package:nivo_plugins/protocol_reading.dart';

/// Maps CareLink `display/message` `patientData` to Nivo protocol readings.
abstract final class GlucoseMapper {
  static const defaultDataSourceId = 'default';

  static FetchReadingsResult snapshotFromPatientData(
    Map<String, dynamic> patientData, {
    required int hours,
  }) {
    final cutoff = DateTime.now().toUtc().subtract(
      Duration(hours: hours.clamp(1, 24)),
    );
    final offset = localOffset(patientData);
    final readings = <Map<String, dynamic>>[];
    final sgs = patientData['sgs'];
    if (sgs is List) {
      for (final entry in sgs) {
        if (entry is! Map<String, dynamic>) {
          continue;
        }
        final mapped = toProtocolReading(entry, trend: null, offset: offset);
        if (mapped != null) {
          readings.add(mapped);
        }
      }
    }
    final history = ProtocolReading.filterSince(readings, cutoff);

    final lastSG = patientData['lastSG'];
    final current = lastSG is Map<String, dynamic>
        ? toProtocolReading(
            lastSG,
            trend: patientData['lastSGTrend']?.toString(),
            offset: offset,
          )
        : null;
    final latest = current ?? (history.isEmpty ? null : history.last);
    if (latest == null) {
      throw StateError('No glucose readings from CareLink');
    }
    if (current != null &&
        !history.any((r) => r['timestamp'] == current['timestamp'])) {
      history.add(current);
      history.sort(
        (a, b) =>
            (a['timestamp'] as String).compareTo(b['timestamp'] as String),
      );
    }
    return FetchReadingsResult(current: latest, history: history);
  }

  /// Returns null for entries without a value (`sg` of 0 means no reading).
  static Map<String, dynamic>? toProtocolReading(
    Map<String, dynamic> entry, {
    required String? trend,
    Duration offset = Duration.zero,
  }) {
    final sg = entry['sg'];
    if (sg is! num || sg <= 0) {
      return null;
    }
    // Current API: `timestamp`; older responses: `datetime`.
    final timestamp = parseTimestamp(
      entry['timestamp'] ?? entry['datetime'],
      offset: offset,
    );
    if (timestamp == null) {
      return null;
    }
    final special = ProtocolReading.specialValueFromMgdl(sg.toInt());
    return {
      'value': special == null ? sg.round() : 0,
      'trend': mapTrend(trend),
      'timestamp': timestamp.toUtc().toIso8601String(),
      'specialValue': special,
    };
  }

  static String mapTrend(String? trend) {
    return switch (trend?.trim().toUpperCase()) {
      'UP_TRIPLE' || 'UP_DOUBLE' => 'doubleUp',
      'UP' => 'singleUp',
      'DOWN' => 'singleDown',
      'DOWN_DOUBLE' || 'DOWN_TRIPLE' => 'doubleDown',
      'NONE' => 'flat',
      _ => 'notComputable',
    };
  }

  /// Offset of the patient's local clock from UTC.
  ///
  /// CareLink sends reading times as local time without an offset. The same
  /// response carries `lastConduitDateTime` (local) and
  /// `lastConduitUpdateServerDateTime` (epoch ms) for roughly the same instant,
  /// so their difference rounded to 15 minutes is the zone offset (DST included).
  static Duration localOffset(Map<String, dynamic> patientData) {
    final local = parseTimestamp(patientData['lastConduitDateTime']);
    final server = patientData['lastConduitUpdateServerDateTime'];
    if (local == null || server is! num) {
      return Duration.zero;
    }
    final serverTime = DateTime.fromMillisecondsSinceEpoch(
      server.toInt(),
      isUtc: true,
    );
    final quarters = (local.difference(serverTime).inSeconds / 900).round();
    return Duration(minutes: quarters * 15);
  }

  /// ISO-8601. A value with an explicit zone is used as is; one without is
  /// patient-local time, converted to UTC with [offset].
  static DateTime? parseTimestamp(Object? raw, {Duration offset = Duration.zero}) {
    if (raw is! String || raw.isEmpty) {
      return null;
    }
    final text = raw.trim();
    final hasZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(text);
    if (hasZone) {
      return DateTime.tryParse(text);
    }
    final local = DateTime.tryParse('${text}Z');
    return local?.subtract(offset);
  }
}
