// Tests for the shared UI helpers and app identity introduced in the UI pass.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:aquaflow_mobile/config/app_info.dart';
import 'package:aquaflow_mobile/utils/formatters.dart';

void main() {
  group('pluralize', () {
    test('singular and plural forms', () {
      expect(pluralize(1, 'cycle'), '1 cycle');
      expect(pluralize(0, 'cycle'), '0 cycles');
      expect(pluralize(3, 'alert'), '3 alerts');
      expect(pluralize(2, 'entry', 'entries'), '2 entries');
    });
  });

  group('formatAge', () {
    test('short relative ages', () {
      expect(formatAge(const Duration(seconds: 1)), 'just now');
      expect(formatAge(const Duration(seconds: -30)), 'just now');
      expect(formatAge(const Duration(seconds: 42)), '42s ago');
      expect(formatAge(const Duration(minutes: 5)), '5 min ago');
      expect(formatAge(const Duration(hours: 2)), '2 h ago');
      expect(formatAge(const Duration(days: 1)), '1 day ago');
      expect(formatAge(const Duration(days: 3)), '3 days ago');
    });

    test('long relative ages are grammatical', () {
      expect(formatAgeLong(const Duration(seconds: 10)), 'just now');
      expect(formatAgeLong(const Duration(minutes: 1)), '1 minute ago');
      expect(formatAgeLong(const Duration(hours: 1)), '1 hour ago');
      expect(formatAgeLong(const Duration(hours: 5)), '5 hours ago');
      expect(formatAgeLong(const Duration(days: 2)), '2 days ago');
    });
  });

  group('userInitials', () {
    test('one or two letters, robust to spacing', () {
      expect(userInitials('admin'), 'A');
      expect(userInitials('Syed Faraz Ahmad'), 'SA');
      expect(userInitials('faraz '), 'F');
      expect(userInitials('  syed   faraz '), 'SF');
      expect(userInitials(''), 'U');
      expect(userInitials(null, fallback: 'A'), 'A');
    });
  });

  test('AppInfo matches pubspec.yaml version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match =
        RegExp(r'^version:\s*([\d.]+)\+(\d+)', multiLine: true).firstMatch(pubspec);
    expect(match, isNotNull);
    expect(AppInfo.version, match!.group(1));
    expect(AppInfo.buildNumber, int.parse(match.group(2)!));
  });
}
