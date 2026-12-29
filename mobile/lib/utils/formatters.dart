// lib/utils/formatters.dart
// Small, pure text helpers shared by every screen so wording is consistent
// ("1 cycle" / "2 cycles", "just now" / "5 min ago") and never ungrammatical.

/// Returns "1 cycle" / "3 cycles". [plural] defaults to `singular + 's'`.
String pluralize(num count, String singular, [String? plural]) {
  final word = count == 1 ? singular : (plural ?? '${singular}s');
  final text = count is int || count == count.roundToDouble()
      ? count.toInt().toString()
      : count.toString();
  return '$text $word';
}

/// Short relative age for a duration that has already elapsed.
/// Negative durations (clock skew) are treated as "just now".
String formatAge(Duration age) {
  if (age.inSeconds < 5) return 'just now';
  if (age.inSeconds < 60) return '${age.inSeconds}s ago';
  if (age.inMinutes < 60) return '${age.inMinutes} min ago';
  if (age.inHours < 24) return '${age.inHours} h ago';
  return '${pluralize(age.inDays, 'day')} ago';
}

/// Long-form relative age ("5 hours ago", "1 day ago").
String formatAgeLong(Duration age) {
  if (age.inMinutes < 1) return 'just now';
  if (age.inMinutes < 60) return '${pluralize(age.inMinutes, 'minute')} ago';
  if (age.inHours < 24) return '${pluralize(age.inHours, 'hour')} ago';
  return '${pluralize(age.inDays, 'day')} ago';
}

/// Avatar initials: first letter of the first and last word ("Syed Faraz" -> "SF"),
/// or just the first letter for a single word ("admin" -> "A").
String userInitials(String? name, {String fallback = 'U'}) {
  final parts = (name ?? '')
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return fallback;
  final first = parts.first[0].toUpperCase();
  if (parts.length == 1) return first;
  return '$first${parts.last[0].toUpperCase()}';
}
