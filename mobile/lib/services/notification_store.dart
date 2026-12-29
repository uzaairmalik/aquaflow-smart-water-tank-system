// lib/services/notification_store.dart
// Persistent Notification Center history (SharedPreferences).
//
// Multi-isolate design: notifications are recorded from the main isolate, the
// foreground-service isolate (30 s alert polling), the WorkManager isolate and
// the FCM background isolate. To avoid those writers overwriting each other:
//   * background isolates only ever APPEND to the history list;
//   * read / deleted / cleared state lives in separate keys that only the UI
//     (main isolate) writes.
// Every read re-loads SharedPreferences from disk so entries appended by other
// isolates become visible.

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_notification.dart';

class NotificationStore {
  static const String historyKey = 'notif_history_v1';
  static const String readKeysKey = 'notif_read_keys_v1';
  static const String deletedKeysKey = 'notif_deleted_keys_v1';
  static const String clearedBeforeKey = 'notif_cleared_before_v1';

  /// Retention: newest [maxEntries] entries no older than [maxAge].
  static const int maxEntries = 200;
  static const Duration maxAge = Duration(days: 30);

  /// Bumped whenever this isolate changes the store (or is told another
  /// isolate did) so listeners such as the Notification Center can reload.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static void notifyChanged() => changes.value++;

  /// Appends [n] unless an entry with the same key already exists.
  /// Returns true if it was added.
  static Future<bool> record(AppNotification n, {DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final list = _decodeList(prefs.getString(historyKey));
      if (list.any((e) => e.key == n.key)) return false;

      list.add(n);
      final pruned = _prune(list, now ?? DateTime.now());
      await prefs.setString(
        historyKey,
        jsonEncode(pruned.map((e) => e.toJson()).toList()),
      );
      notifyChanged();
      return true;
    } catch (e) {
      debugPrint('NotificationStore.record failed: $e');
      return false;
    }
  }

  /// Visible history (not deleted, not cleared), newest first.
  static Future<List<AppNotification>> loadVisible() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final deleted = (prefs.getStringList(deletedKeysKey) ?? const []).toSet();
    final clearedBefore =
        DateTime.tryParse(prefs.getString(clearedBeforeKey) ?? '');
    final list = _decodeList(prefs.getString(historyKey))
        .where((n) => !deleted.contains(n.key))
        .where((n) => clearedBefore == null || n.receivedAt.isAfter(clearedBefore))
        .toList()
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    return list;
  }

  static Future<Set<String>> loadReadKeys() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(readKeysKey) ?? const []).toSet();
  }

  // ── UI-only writers (main isolate) ────────────────────────────────────────

  static Future<void> saveReadKeys(Set<String> keys, Iterable<String> existing) async {
    final prefs = await SharedPreferences.getInstance();
    final keep = existing.toSet();
    await prefs.setStringList(
      readKeysKey,
      keys.where(keep.contains).toList(),
    );
  }

  static Future<Set<String>> loadDeletedKeys() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(deletedKeysKey) ?? const []).toSet();
  }

  static Future<void> saveDeletedKeys(Set<String> keys) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(deletedKeysKey, keys.toList());
  }

  static Future<DateTime?> loadClearedBefore() async {
    final prefs = await SharedPreferences.getInstance();
    return DateTime.tryParse(prefs.getString(clearedBeforeKey) ?? '');
  }

  static Future<void> saveClearedBefore(DateTime? when) async {
    final prefs = await SharedPreferences.getInstance();
    if (when == null) {
      await prefs.remove(clearedBeforeKey);
    } else {
      await prefs.setString(clearedBeforeKey, when.toIso8601String());
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  static List<AppNotification> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .map(AppNotification.tryFromJson)
          .whereType<AppNotification>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  static List<AppNotification> _prune(List<AppNotification> list, DateTime now) {
    final cutoff = now.subtract(maxAge);
    final kept = list.where((n) => n.receivedAt.isAfter(cutoff)).toList()
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    return kept.length > maxEntries ? kept.sublist(0, maxEntries) : kept;
  }
}
