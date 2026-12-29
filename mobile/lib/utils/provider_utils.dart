// lib/utils/provider_utils.dart
// Optional provider lookups for shared widgets that should still render when
// embedded in a smaller provider tree (e.g. isolated widget tests).

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

/// Like `context.watch<T>()`, but returns null instead of throwing when no
/// provider of type [T] is above [context].
T? maybeWatch<T>(BuildContext context) {
  try {
    return context.watch<T>();
  } on ProviderNotFoundException {
    return null;
  }
}

/// Like `context.read<T>()` (no rebuild dependency, safe in callbacks), but
/// returns null instead of throwing when no provider of type [T] exists.
T? maybeRead<T>(BuildContext context) {
  try {
    return context.read<T>();
  } on ProviderNotFoundException {
    return null;
  }
}
