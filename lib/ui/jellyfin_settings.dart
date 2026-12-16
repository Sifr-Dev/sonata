/// Jellyfin connection helpers (pure) for the rebuilt settings
/// Integrations page. The connect form lives in settings_view;
/// these helpers are shared with tests.
library;

import 'dart:ui' show Locale;

import '../core/errors.dart';

/// EN/AR pair picker by locale.
String tr2(Locale? locale, String en, String ar) =>
    locale?.languageCode == 'ar' ? ar : en;

/// Normalizes a user-entered Jellyfin address: trims, prepends
/// `https://` when no scheme, drops trailing slashes.
String normalizeJellyfinUrl(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return '';
  final lower = value.toLowerCase();
  if (lower.startsWith('//')) {
    value = 'https:$value';
  } else if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    value = 'https://$value';
  }
  return value.replaceFirst(RegExp(r'/+$'), '');
}

/// Fixed mask for a stored access token (never render the token).
String maskJellyfinToken(String token) => token.isEmpty ? '' : '••••••••';

/// Honest one-line message for a connect [Failure] (EN/AR).
String jellyfinFailureText(Failure failure, {required bool arabic}) =>
    switch (failure) {
      Failure.offline =>
        arabic
            ? 'تعذّر الاتصال بالخادم. تحقق من الاتصال والعنوان.'
            : 'Could not reach the server. Check the connection and address.',
      Failure.timeout =>
        arabic ? 'انتهت مهلة الاتصال بالخادم.' : 'The server timed out.',
      Failure.access =>
        arabic
            ? 'تم رفض الوصول. تحقق من اسم المستخدم وكلمة المرور.'
            : 'Access denied. Check your username and password.',
      Failure.server =>
        arabic
            ? 'الخادم غير متاح. حاول لاحقاً.'
            : 'The server is unavailable. Try again later.',
      _ =>
        arabic
            ? 'حدث خطأ ما. حاول مجدداً.'
            : 'Something went wrong. Try again.',
    };
