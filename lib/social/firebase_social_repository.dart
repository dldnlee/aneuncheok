import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'identity.dart';
import 'models.dart';
import 'social_repository.dart';

/// Monday of the week [d] falls in, as `YYYY-MM-DD`.
///
/// Must match the week used by `ProgressStore` for weekly XP, because the
/// weekly leaderboard only lists players whose `weekKey` is the current week.
String mondayKey(DateTime d) {
  final monday = DateTime(d.year, d.month, d.day - (d.weekday - 1));
  return '${monday.year.toString().padLeft(4, '0')}-'
      '${monday.month.toString().padLeft(2, '0')}-'
      '${monday.day.toString().padLeft(2, '0')}';
}

/// Friends and the weekly leaderboard backed by Cloud Firestore.
///
/// Data model and security rules: see `firebase/README.md`. One public profile
/// per player at `profiles/{friendCode}`; the friends list is kept on the
/// device only.
///
/// [signIn] returns the id of the signed-in (anonymous) user and must have the
/// user signed in before it completes. It is injected so this class does not
/// depend on Firebase Auth and can be tested without it.
class FirebaseSocialRepository implements SocialRepository {
  FirebaseSocialRepository({
    required FirebaseFirestore firestore,
    required Future<String> Function() signIn,
    SharedPreferences? prefs,
    DateTime Function()? clock,
  }) : _db = firestore,
       _signIn = signIn,
       _prefs = prefs,
       _clock = clock ?? DateTime.now {
    _friendCodes.addAll(_prefs?.getStringList(friendsKey) ?? const []);
  }

  /// Where the friend codes are stored on the device. Separate from the demo
  /// repository's key, so simulated codes never carry over.
  static const friendsKey = 'online_friends_v1';

  /// Count queries are capped here (the security rules require a limit).
  static const countLimit = 1000;

  final FirebaseFirestore _db;
  final Future<String> Function() _signIn;
  final SharedPreferences? _prefs;
  final DateTime Function() _clock;

  final Set<String> _friendCodes = <String>{};

  /// The week my profile was last published for, so the player counts can
  /// leave me out.
  String? _publishedWeek;

  CollectionReference<Map<String, dynamic>> get _profiles =>
      _db.collection('profiles');

  @override
  bool get isDemo => false;

  @override
  List<String> get sampleCodes => const [];

  String get _week => mondayKey(_clock());

  @override
  Future<void> publish(PublicProfile me) async {
    final uid = await _signIn();
    final week = _week;
    await _profiles.doc(me.code).set({
      'ownerUid': uid,
      'nickname': me.nickname,
      'avatar': me.avatar,
      'totalXp': me.totalXp,
      'weeklyXp': me.weeklyXp,
      'weekKey': week,
      'streak': me.streak,
      'completed': me.completed,
      'badgeCount': me.badgeCount,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    _publishedWeek = week;
  }

  @override
  Future<List<PublicProfile>> friends() async {
    if (_friendCodes.isEmpty) return const [];
    await _signIn();
    final week = _week;
    final snaps = await Future.wait(
      _friendCodes.map((code) => _profiles.doc(code).get()),
    );
    return [
      for (final snap in snaps)
        if (snap.exists) ?_profileFrom(snap.id, snap.data(), week),
    ];
  }

  @override
  Future<GlobalBoard> globalBoard(PublicProfile me, {int limit = 20}) async {
    await _signIn();
    final week = _week;
    final thisWeek = _profiles.where('weekKey', isEqualTo: week);

    // One extra row, in case I am in the top list and get filtered out.
    final topSnap = await thisWeek
        .orderBy('weeklyXp', descending: true)
        .orderBy('totalXp', descending: true)
        .limit(limit + 1)
        .get();
    final top = [
      for (final doc in topSnap.docs)
        if (doc.id != me.code) ?_profileFrom(doc.id, doc.data(), week),
    ].take(limit).toList();

    final everyone = await thisWeek.limit(countLimit).count().get();
    final ahead = await thisWeek
        .where('weeklyXp', isGreaterThan: me.weeklyXp)
        .limit(countLimit)
        .count()
        .get();

    final iAmOnTheBoard = _publishedWeek == week;
    final others = (everyone.count ?? 0) - (iAmOnTheBoard ? 1 : 0);
    return GlobalBoard(
      top: top,
      totalPlayers: others < 0 ? 0 : others,
      playersAheadOfMe: ahead.count ?? 0,
    );
  }

  @override
  Future<AddFriendResult> addFriend(String code, {required String myCode}) async {
    final normalized = normalizeCode(code);
    if (normalized == null) return AddFriendResult.invalidCode;
    if (normalized == myCode) return AddFriendResult.selfCode;
    if (_friendCodes.contains(normalized)) return AddFriendResult.alreadyFriends;

    await _signIn();
    final snap = await _profiles.doc(normalized).get();
    if (!snap.exists) return AddFriendResult.notFound;

    _friendCodes.add(normalized);
    await _saveFriends();
    return AddFriendResult.added;
  }

  @override
  Future<void> removeFriend(String code) async {
    if (_friendCodes.remove(code)) await _saveFriends();
  }

  Future<void> _saveFriends() async {
    await _prefs?.setStringList(friendsKey, _friendCodes.toList());
  }

  /// Builds a profile from a stored document, or returns null when the data is
  /// malformed (so one bad document cannot break a whole leaderboard).
  /// Weekly XP only counts when the profile was published this week.
  PublicProfile? _profileFrom(
    String code,
    Map<String, dynamic>? data,
    String week,
  ) {
    if (data == null) return null;
    try {
      return PublicProfile(
        code: code,
        nickname: data['nickname'] as String,
        avatar: data['avatar'] as String,
        totalXp: (data['totalXp'] as num).toInt(),
        weeklyXp: data['weekKey'] == week
            ? (data['weeklyXp'] as num).toInt()
            : 0,
        streak: (data['streak'] as num).toInt(),
        completed: (data['completed'] as num).toInt(),
        badgeCount: (data['badgeCount'] as num).toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}
