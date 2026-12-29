// lib/providers/notification_center_provider.dart
// State for the Notification Center screen and the header bell badge.

import 'package:flutter/widgets.dart';
import '../models/app_notification.dart';
import '../services/notification_store.dart';

class NotificationCenterProvider extends ChangeNotifier with WidgetsBindingObserver {
  final bool _observeLifecycle;

  List<AppNotification> _items = const [];
  Set<String> _readKeys = {};
  bool _isLoading = false;
  bool _loadedOnce = false;
  bool _disposed = false;

  NotificationCenterProvider({bool observeLifecycle = true})
      : _observeLifecycle = observeLifecycle {
    NotificationStore.changes.addListener(_onStoreChanged);
    if (_observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
    }
    load();
  }

  // ── Getters ───────────────────────────────────────────────────────────────
  List<AppNotification> get items => _items;
  List<AppNotification> get unreadItems =>
      _items.where((n) => !_readKeys.contains(n.key)).toList();
  int get unreadCount => _items.where((n) => !_readKeys.contains(n.key)).length;
  bool get isLoading => _isLoading;
  bool get hasLoaded => _loadedOnce;
  bool isRead(AppNotification n) => _readKeys.contains(n.key);

  AppNotification? findByKey(String key) {
    for (final n in _items) {
      if (n.key == key) return n;
    }
    return null;
  }

  // ── Loading ──────────────────────────────────────────────────────────────
  Future<void> load() async {
    _isLoading = true;
    try {
      final items = await NotificationStore.loadVisible();
      final read = await NotificationStore.loadReadKeys();
      if (_disposed) return;
      _items = items;
      _readKeys = read;
    } catch (e) {
      debugPrint('NotificationCenterProvider.load failed: $e');
    } finally {
      _isLoading = false;
      _loadedOnce = true;
      if (!_disposed) notifyListeners();
    }
  }

  void _onStoreChanged() => load();

  /// Entries written by background isolates (foreground service, WorkManager,
  /// FCM background handler) become visible when the app returns.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  // ── Read state ───────────────────────────────────────────────────────────
  Future<void> markRead(String key) async {
    if (_readKeys.contains(key)) return;
    _readKeys = {..._readKeys, key};
    notifyListeners();
    await NotificationStore.saveReadKeys(_readKeys, _items.map((n) => n.key));
  }

  Future<void> markUnread(String key) async {
    if (!_readKeys.contains(key)) return;
    _readKeys = {..._readKeys}..remove(key);
    notifyListeners();
    await NotificationStore.saveReadKeys(_readKeys, _items.map((n) => n.key));
  }

  Future<void> markAllRead() async {
    if (unreadCount == 0) return;
    _readKeys = {..._readKeys, ..._items.map((n) => n.key)};
    notifyListeners();
    await NotificationStore.saveReadKeys(_readKeys, _items.map((n) => n.key));
  }

  // ── Delete / clear (both undoable) ───────────────────────────────────────
  Future<void> delete(String key) async {
    final deleted = await NotificationStore.loadDeletedKeys();
    deleted.add(key);
    await NotificationStore.saveDeletedKeys(deleted);
    _items = _items.where((n) => n.key != key).toList();
    notifyListeners();
  }

  Future<void> undoDelete(String key) async {
    final deleted = await NotificationStore.loadDeletedKeys();
    deleted.remove(key);
    await NotificationStore.saveDeletedKeys(deleted);
    await load();
  }

  /// Hides everything received up to now. Returns the previous cutoff so the
  /// caller can offer Undo.
  Future<DateTime?> clearAll({DateTime? now}) async {
    final previous = await NotificationStore.loadClearedBefore();
    await NotificationStore.saveClearedBefore(now ?? DateTime.now());
    _items = const [];
    notifyListeners();
    return previous;
  }

  Future<void> undoClearAll(DateTime? previousCutoff) async {
    await NotificationStore.saveClearedBefore(previousCutoff);
    await load();
  }

  @override
  void dispose() {
    _disposed = true;
    NotificationStore.changes.removeListener(_onStoreChanged);
    if (_observeLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }
}
