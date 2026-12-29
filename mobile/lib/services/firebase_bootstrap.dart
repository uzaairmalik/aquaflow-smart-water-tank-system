// lib/services/firebase_bootstrap.dart
// Single, memoised Firebase initialisation shared by notifications and auth.
// Auth needs Firebase at the splash screen, while notifications initialise it
// in the background after the first frame; both must use the same future.

import 'package:firebase_core/firebase_core.dart';

class FirebaseBootstrap {
  static Future<FirebaseApp>? _init;

  static Future<FirebaseApp> ensureInitialized() {
    if (Firebase.apps.isNotEmpty) return Future.value(Firebase.app());
    return _init ??= Firebase.initializeApp().catchError((Object e) {
      _init = null; // allow a retry on the next call
      throw e;
    });
  }
}
