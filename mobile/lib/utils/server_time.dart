// lib/utils/server_time.dart
// The Flask backend (Render, UTC clock) sends timestamps WITHOUT a timezone,
// e.g. "2026-12-15T15:40:29" for 20:40 in Pakistan (UTC+5). Verified against
// the server clock (/api/health) and a pump command sent at 20:40 PKT.
// Parsing those as local time made times 5 h off on Pakistani phones
// (chart labels, History days, and a false "4H STALE" prediction banner).

import '../config/api_config.dart';

/// Parses a backend timestamp into the phone's local time.
/// Strings with an explicit zone ("Z", "+05:00") are honoured as-is;
/// zone-less strings are treated as UTC when [ApiConfig.serverTimestampsAreUtc].
/// Returns null for empty or unparseable values.
DateTime? parseServerTime(Object? raw) {
  final s = raw?.toString().trim() ?? '';
  if (s.isEmpty) return null;

  final hasZone = RegExp(r'(Z|[+-]\d{2}(:?\d{2})?)$', caseSensitive: false).hasMatch(s);
  if (hasZone || !ApiConfig.serverTimestampsAreUtc) {
    return DateTime.tryParse(s)?.toLocal();
  }
  // "2026-12-15T15:40:29" / "2026-12-15 15:40:29" -> UTC -> local
  return DateTime.tryParse('${s.replaceFirst(' ', 'T')}Z')?.toLocal() ??
      DateTime.tryParse(s);
}
