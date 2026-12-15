/// Holds Android's `WifiManager.MulticastLock` across cast
/// discovery passes via the native `sonata/multicast` channel
/// (registered in `MainActivity.kt`).
///
/// Android's Wi-Fi stack drops multicast packets unless a
/// MulticastLock is held — without it, SSDP NOTIFY advertisements
/// and multicast mDNS replies never reach the Dart UDP sockets
/// (unicast M-SEARCH replies still work, which is why discovery
/// appeared to work on many networks). Discovery code acquires
/// the lock before binding its socket and releases it when the
/// collection window closes; the native side reference-counts, so
/// overlapping DLNA + Chromecast passes are safe.
///
/// Best-effort by design: every failure (desktop, tests, missing
/// native side) degrades to "no lock" and discovery proceeds
/// exactly as before.
library;

import 'package:flutter/services.dart';

const MethodChannel _multicastChannel = MethodChannel('sonata/multicast');

/// Acquires the discovery multicast lock. Returns whether the
/// native side reports it held; false anywhere the channel is
/// unavailable.
Future<bool> acquireDiscoveryMulticastLock() async {
  try {
    return await _multicastChannel.invokeMethod<bool>('acquire') ?? false;
  } catch (_) {
    return false;
  }
}

/// Releases one acquisition from [acquireDiscoveryMulticastLock].
/// Never throws.
Future<void> releaseDiscoveryMulticastLock() async {
  try {
    await _multicastChannel.invokeMethod<void>('release');
  } catch (_) {
    // No native side / already released: nothing to do.
  }
}
