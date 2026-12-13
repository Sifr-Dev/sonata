import 'package:cloud_firestore/cloud_firestore.dart' hide Source;
import 'package:cloud_firestore/cloud_firestore.dart' as firestore show Source;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../firebase_options.dart';
import '../domain/track.dart';
import '../state.dart';
import 'catalog.dart';

class Cloud {
  /// Project `sonata-bf99d`, registered by FlutterFire CLI.
  /// Falls back to build-time defines when no generated config exists.
  static FirebaseOptions get options {
    try {
      final generated = DefaultFirebaseOptions.currentPlatform;
      if (generated.projectId.isNotEmpty) return generated;
    } catch (_) {
      // No generated config for this platform — use the defines below.
    }
    return const FirebaseOptions(
      apiKey: String.fromEnvironment('FIREBASE_API_KEY'),
      appId: String.fromEnvironment('FIREBASE_APP_ID'),
      messagingSenderId: String.fromEnvironment('FIREBASE_SENDER_ID'),
      projectId: String.fromEnvironment('FIREBASE_PROJECT_ID'),
    );
  }

  static bool get enabled =>
      options.projectId.isNotEmpty &&
      options.appId.isNotEmpty &&
      options.apiKey.isNotEmpty &&
      options.messagingSenderId.isNotEmpty;
  static Future<Cloud> connect() async {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: options);
    return Cloud();
  }

  String? get account => FirebaseAuth.instance.currentUser?.email;
  Future<void> enter(String email, String password, bool register) async {
    final auth = FirebaseAuth.instance;
    if (register) {
      await auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
    } else {
      await auth.signInWithEmailAndPassword(email: email, password: password);
    }
  }

  Future<void> leave() => FirebaseAuth.instance.signOut();

  /// Web OAuth client id from android/app/google-services.json
  /// (oauth_client type 3). Required on Android for an ID token.
  static const _googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '1065396181291-157oq2vgjkr30eg3lhidq2ukp55seoi7.apps.googleusercontent.com',
  );
  static bool _googleInitialized = false;

  Future<void> enterGoogle() async {
    try {
      if (!_googleInitialized) {
        await GoogleSignIn.instance.initialize(
          serverClientId: _googleServerClientId,
        );
        _googleInitialized = true;
      }
      final account = await GoogleSignIn.instance.authenticate();
      final credential = GoogleAuthProvider.credential(
        idToken: account.authentication.idToken,
      );
      await FirebaseAuth.instance.signInWithCredential(credential);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return;
      rethrow;
    }
  }

  DocumentReference<Map<String, dynamic>> get _doc => FirebaseFirestore.instance
      .collection('libraries')
      .doc(FirebaseAuth.instance.currentUser!.uid);
  Future<void> backup(Map<String, List<Track>> lists) async {
    await _doc
        .set({
          'lists': [
            for (final entry in lists.entries)
              {
                'name': entry.key,
                'tracks': [
                  for (final t in entry.value)
                    if (t.source != Source.device) t.toJson(),
                ],
              },
          ],
        })
        .timeout(const Duration(seconds: 20));
  }

  Future<Map<String, List<Track>>> restore() async {
    final snapshot = await _doc.get(
      const GetOptions(source: firestore.Source.server),
    );
    if (!snapshot.exists) throw Failure.missing;
    final result = <String, List<Track>>{};
    for (final list in snapshot.data()!['lists']) {
      final String name = list['name'];
      if (name.isEmpty || name.startsWith('@')) continue;
      final tracks = <Track>[];
      for (final row in list['tracks']) {
        final t = Track.fromJson(Map<String, dynamic>.from(row));
        if (RegExp(r'^audio:[a-zA-Z0-9]+$').hasMatch(t.id) ||
            t.live && t.url.startsWith('https://')) {
          tracks.add(t);
        }
      }
      result[name] = tracks;
    }
    return result;
  }
}

final cloud = FutureProvider((_) => Cloud.connect());
final cloudAction = Provider((ref) => CloudAction(ref));

class CloudAction {
  CloudAction(this.ref);
  final Ref ref;
  Future<void> sync(bool upload) async {
    final service = await ref.read(cloud.future);
    final data = await ref.read(shelves.future);
    if (upload) return service.backup(data);
    final remote = await service.restore();
    for (final e in remote.entries) {
      await ref.read(shelves.notifier).save(e.key, [
        ...?data[e.key],
        ...e.value,
      ]);
    }
  }
}
