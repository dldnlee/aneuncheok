import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_social_repository.dart';
import 'social_repository.dart';

/// Online friends and rankings are off unless the app is built with
/// `--dart-define=ONLINE_SOCIAL=true`.
///
/// Keep it off until the opt-in screen, the "delete my online profile" button,
/// the privacy policy and the Play Data safety form are done: with it on, every
/// app start publishes the player's nickname, avatar and stats to Firestore.
const onlineSocialEnabled = bool.fromEnvironment('ONLINE_SOCIAL');

/// The Firestore-backed repository, or null when online mode is off or cannot
/// start (then the app keeps using the labeled demo players).
///
/// Only Android is set up: iOS needs a `GoogleService-Info.plist` and the web
/// needs a Firebase web config, neither of which exists yet.
Future<SocialRepository?> createOnlineRepository(
  SharedPreferences prefs,
) async {
  if (!onlineSocialEnabled) return null;
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    // Reads android/app/google-services.json through the Google Services
    // Gradle plugin. Throws when that file was not part of the build.
    await Firebase.initializeApp();
    return FirebaseSocialRepository(
      firestore: FirebaseFirestore.instance,
      signIn: _anonymousUid,
      prefs: prefs,
    );
  } catch (error) {
    debugPrint('Online social is unavailable, using demo players: $error');
    return null;
  }
}

Future<String> _anonymousUid() async {
  final auth = FirebaseAuth.instance;
  final user = auth.currentUser ?? (await auth.signInAnonymously()).user;
  if (user == null) throw StateError('Anonymous sign-in returned no user');
  return user.uid;
}
