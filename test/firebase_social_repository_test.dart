import 'dart:io';
import 'dart:math';

import 'package:aneuncheok/social/firebase_social_repository.dart';
import 'package:aneuncheok/social/identity.dart';
import 'package:aneuncheok/social/models.dart';
import 'package:aneuncheok/social/social_repository.dart';
import 'package:aneuncheok/social/social_store.dart';
import 'package:aneuncheok/state/progress_store.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A Wednesday; its week starts on Monday 2026-01-05.
final _wed = DateTime(2026, 1, 7, 12);
const _week = '2026-01-05';

PublicProfile _me({int weekly = 50, int total = 300}) => PublicProfile(
  code: 'MYC4DE',
  nickname: '용감한 개구리',
  avatar: '🐸',
  totalXp: total,
  weeklyXp: weekly,
  streak: 3,
  completed: 12,
  badgeCount: 2,
);

/// Stores a profile directly, like another player's device would.
Future<void> _put(
  FakeFirebaseFirestore db,
  String code, {
  int weekly = 0,
  int total = 100,
  String week = _week,
  Map<String, Object?> extra = const {},
}) {
  return db.collection('profiles').doc(code).set({
    'ownerUid': 'uid-$code',
    'nickname': '씩씩한 판다',
    'avatar': '🐼',
    'totalXp': total,
    'weeklyXp': weekly,
    'weekKey': week,
    'streak': 1,
    'completed': 5,
    'badgeCount': 1,
    'updatedAt': Timestamp.fromDate(DateTime(2026, 1, 6)),
    ...extra,
  });
}

void main() {
  late FakeFirebaseFirestore db;
  late int signIns;

  FirebaseSocialRepository repo({SharedPreferences? prefs}) =>
      FirebaseSocialRepository(
        firestore: db,
        signIn: () async {
          signIns++;
          return 'uid-me';
        },
        prefs: prefs,
        clock: () => _wed,
      );

  setUp(() {
    db = FakeFirebaseFirestore();
    signIns = 0;
    SharedPreferences.setMockInitialValues({});
  });

  group('mondayKey', () {
    test('is the Monday of the week, zero padded', () {
      expect(mondayKey(DateTime(2026, 1, 5)), _week); // Monday
      expect(mondayKey(DateTime(2026, 1, 7)), _week); // Wednesday
      expect(mondayKey(DateTime(2026, 1, 11, 23, 59)), _week); // Sunday
      expect(mondayKey(DateTime(2026, 1, 12)), '2026-01-12');
    });

    test('crosses month and year boundaries', () {
      expect(mondayKey(DateTime(2026, 1, 1)), '2025-12-29');
      expect(mondayKey(DateTime(2026, 3, 1)), '2026-02-23');
    });
  });

  group('publish', () {
    test('stores exactly the fields the security rules allow', () async {
      await repo().publish(_me());
      final doc = await db.collection('profiles').doc('MYC4DE').get();
      final data = doc.data()!;

      expect(data['ownerUid'], 'uid-me');
      expect(data['nickname'], '용감한 개구리');
      expect(data['avatar'], '🐸');
      expect(data['totalXp'], 300);
      expect(data['weeklyXp'], 50);
      expect(data['weekKey'], _week);
      expect(data['streak'], 3);
      expect(data['completed'], 12);
      expect(data['badgeCount'], 2);
      expect(data['updatedAt'], isNotNull);

      final rules = File('firebase/firestore.rules').readAsStringSync();
      final allowed = RegExp(r'hasOnly\(\[(.*?)\]\)', dotAll: true)
          .firstMatch(rules)!
          .group(1)!;
      final names = RegExp(r"'(\w+)'").allMatches(allowed).map((m) => m[1]);
      expect(data.keys.toSet(), names.toSet());
    });

    test('publishing again updates the same document', () async {
      final r = repo();
      await r.publish(_me());
      await r.publish(_me(weekly: 90, total: 340));
      final all = await db.collection('profiles').get();
      expect(all.docs, hasLength(1));
      expect(all.docs.single.data()['totalXp'], 340);
    });

    test('signs in before writing', () async {
      await repo().publish(_me());
      expect(signIns, 1);
    });
  });

  group('friends', () {
    test('starts empty without touching the network', () async {
      expect(await repo().friends(), isEmpty);
      expect(signIns, 0);
    });

    test('lists added friends with their current stats', () async {
      await _put(db, 'FRND24', weekly: 70, total: 500);
      final r = repo();
      expect(
        await r.addFriend('frn-d24', myCode: 'MYC4DE'),
        AddFriendResult.added,
      );
      final friends = await r.friends();
      expect(friends, hasLength(1));
      expect(friends.single.code, 'FRND24');
      expect(friends.single.weeklyXp, 70);
      expect(friends.single.totalXp, 500);
      expect(friends.single.nickname, '씩씩한 판다');
    });

    test('last week\'s weekly XP counts as zero', () async {
      await _put(db, 'ELDWK2', weekly: 400, total: 900, week: '2025-12-29');
      final r = repo();
      await r.addFriend('ELDWK2', myCode: 'MYC4DE');
      final friend = (await r.friends()).single;
      expect(friend.weeklyXp, 0);
      expect(friend.totalXp, 900);
    });

    test('skips friends whose profile is gone or malformed', () async {
      await _put(db, 'GNE234');
      await _put(db, 'BAD234', extra: {'totalXp': 'lots'});
      await _put(db, 'GD2345', weekly: 5);
      final r = repo();
      for (final code in ['GNE234', 'BAD234', 'GD2345']) {
        await r.addFriend(code, myCode: 'MYC4DE');
      }
      await db.collection('profiles').doc('GNE234').delete();
      expect((await r.friends()).map((f) => f.code), ['GD2345']);
    });

    test('are kept on the device, not on the server', () async {
      await _put(db, 'FRND24');
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await repo(prefs: prefs).addFriend('FRND24', myCode: 'MYC4DE');

      // A new instance (app restart) remembers them.
      final again = repo(prefs: prefs);
      expect((await again.friends()).map((f) => f.code), ['FRND24']);

      await again.removeFriend('FRND24');
      expect(await repo(prefs: prefs).friends(), isEmpty);
      // Nothing about the friend list was written to Firestore.
      expect((await db.collection('profiles').get()).docs, hasLength(1));
    });

    test('addFriend reports every outcome', () async {
      await _put(db, 'FRND24');
      final r = repo();
      expect(
        await r.addFriend('nope', myCode: 'MYC4DE'),
        AddFriendResult.invalidCode,
      );
      expect(
        await r.addFriend('MYC4DE', myCode: 'MYC4DE'),
        AddFriendResult.selfCode,
      );
      expect(
        await r.addFriend('ZZZZZZ', myCode: 'MYC4DE'),
        AddFriendResult.notFound,
      );
      expect(
        await r.addFriend('FRND24', myCode: 'MYC4DE'),
        AddFriendResult.added,
      );
      expect(
        await r.addFriend('FRND24', myCode: 'MYC4DE'),
        AddFriendResult.alreadyFriends,
      );
    });

    test('removing an unknown code is harmless', () async {
      await repo().removeFriend('UNKNOWN');
    });
  });

  group('globalBoard', () {
    test('ranks this week\'s players and leaves me out of the top', () async {
      await _put(db, 'AAAAAA', weekly: 10, total: 100);
      await _put(db, 'BBBBBB', weekly: 90, total: 100);
      await _put(db, 'CCCCCC', weekly: 40, total: 100);
      final r = repo();
      await r.publish(_me(weekly: 50));

      final board = await r.globalBoard(_me(weekly: 50));
      expect(board.top.map((p) => p.code), ['BBBBBB', 'CCCCCC', 'AAAAAA']);
      expect(board.top.map((p) => p.code), isNot(contains('MYC4DE')));
      expect(board.totalPlayers, 3);
      expect(board.playersAheadOfMe, 1);
    });

    test('breaks ties by total XP', () async {
      await _put(db, 'LWTT23', weekly: 30, total: 100);
      await _put(db, 'HGHT23', weekly: 30, total: 800);
      final board = await repo().globalBoard(_me(weekly: 0));
      expect(board.top.map((p) => p.code), ['HGHT23', 'LWTT23']);
    });

    test('caps the list at the limit', () async {
      for (var i = 0; i < 8; i++) {
        await _put(db, 'PLYR2${i + 2}', weekly: i * 10);
      }
      final board = await repo().globalBoard(_me(weekly: 0), limit: 5);
      expect(board.top, hasLength(5));
      expect(board.top.first.weeklyXp, 70);
      expect(board.totalPlayers, 8);
    });

    test('ignores players from other weeks', () async {
      await _put(db, 'THSWK2', weekly: 20);
      await _put(db, 'LSTWK2', weekly: 999, week: '2025-12-29');
      final board = await repo().globalBoard(_me(weekly: 5));
      expect(board.top.map((p) => p.code), ['THSWK2']);
      expect(board.totalPlayers, 1);
      expect(board.playersAheadOfMe, 1);
    });

    test('counts everyone when I have not published yet', () async {
      await _put(db, 'AAAAAA', weekly: 10);
      await _put(db, 'BBBBBB', weekly: 20);
      final board = await repo().globalBoard(_me(weekly: 0));
      expect(board.totalPlayers, 2);
      expect(board.playersAheadOfMe, 2);
    });

    test('an empty board is fine', () async {
      final board = await repo().globalBoard(_me());
      expect(board.top, isEmpty);
      expect(board.totalPlayers, 0);
      expect(board.playersAheadOfMe, 0);
    });
  });

  group('basics', () {
    test('is not a demo', () {
      expect(repo().isDemo, isFalse);
      expect(repo().sampleCodes, isEmpty);
    });

    test('every generated identity fits the security rules', () {
      // firestore.rules: nickname 2-24 characters, avatar 1-16 characters.
      for (final adjective in adjectives) {
        for (final animal in animals) {
          final nickname = '$adjective ${animal.name}';
          expect(nickname.runes.length, inInclusiveRange(2, 24));
          expect(animal.emoji.runes.length, inInclusiveRange(1, 16));
        }
      }
      for (var seed = 0; seed < 200; seed++) {
        final code = generateFriendCode(Random(seed));
        expect(RegExp(r'^[A-Z0-9]{6}$').hasMatch(code), isTrue);
      }
    });
  });

  group('SocialStore when the server cannot be reached', () {
    late SocialStore social;

    setUp(() {
      final progress = ProgressStore(clock: () => _wed);
      social = SocialStore(
        progress: progress,
        repository: _OfflineRepository(),
        random: Random(1),
      );
    });

    test('addFriend reports failed instead of throwing', () async {
      expect(await social.addFriend('FRND24'), AddFriendResult.failed);
    });

    test('invalid codes are still caught locally', () async {
      expect(await social.addFriend('bad'), AddFriendResult.invalidCode);
    });

    test('removeFriend does not throw', () async {
      await social.removeFriend('FRND24');
    });

    test('refresh marks the board as failed', () async {
      await social.refresh();
      expect(social.failed, isTrue);
      expect(social.loading, isFalse);
    });
  });
}

class _OfflineRepository implements SocialRepository {
  @override
  bool get isDemo => false;

  @override
  List<String> get sampleCodes => const [];

  Never _offline() => throw const SocketException('offline');

  @override
  Future<void> publish(PublicProfile me) async => _offline();

  @override
  Future<List<PublicProfile>> friends() async => _offline();

  @override
  Future<GlobalBoard> globalBoard(PublicProfile me, {int limit = 20}) async =>
      _offline();

  @override
  Future<AddFriendResult> addFriend(
    String code, {
    required String myCode,
  }) async => _offline();

  @override
  Future<void> removeFriend(String code) async => _offline();
}
