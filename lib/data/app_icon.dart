/// Switchable launcher icons (Super-Namida customization).
///
/// AndroidManifest declares one always-enabled default alias plus
/// disabled alternates; choosing an icon enables exactly that
/// alias via the native `sonata/appIcon` channel (MainActivity
/// stays enabled and carries no LAUNCHER filter). Best-effort:
/// missing channel (desktop/tests) reports false.
library;

import 'package:flutter/services.dart';

/// Launcher icon variants.
enum AppIconChoice {
  standard,
  wave,
  disc;

  /// Tolerant parse of a stored name; unknown/missing → [standard].
  static AppIconChoice fromStored(String? value) => AppIconChoice.values
      .firstWhere((c) => c.name == value, orElse: () => AppIconChoice.standard);
}

/// Prefs key for the chosen launcher icon.
abstract final class AppIconKeys {
  static const String choice = 'appearance.appIcon.v1';
}

const MethodChannel _appIconChannel = MethodChannel('sonata/appIcon');

/// Switches the launcher icon to [choice]. Returns whether the
/// native side accepted the switch.
Future<bool> setAppIconChoice(AppIconChoice choice) async {
  try {
    return await _appIconChannel.invokeMethod<bool>('set', {
          'name': choice.name,
        }) ??
        false;
  } catch (_) {
    return false;
  }
}
