// Run with: npm test   (starts the Firestore emulator, needs Java 21+)
const { test, before, after, beforeEach } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const {
  doc,
  setDoc,
  getDoc,
  getDocs,
  deleteDoc,
  collection,
  query,
  where,
  orderBy,
  limit,
  serverTimestamp,
  getCountFromServer,
} = require('firebase/firestore');

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-aneuncheok',
    firestore: {
      rules: fs.readFileSync(path.join(__dirname, '..', 'firestore.rules'), 'utf8'),
    },
  });
});

after(async () => {
  await env.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
});

const WEEK = '2026-11-23';

/** A valid profile owned by [uid]; override fields to build invalid ones. */
function profile(uid, overrides = {}) {
  return {
    ownerUid: uid,
    nickname: '용감한 개구리',
    avatar: '🐸',
    totalXp: 190,
    weeklyXp: 40,
    weekKey: WEEK,
    streak: 4,
    completed: 16,
    badgeCount: 2,
    updatedAt: serverTimestamp(),
    ...overrides,
  };
}

const db = (uid) => env.authenticatedContext(uid).firestore();
const anon = () => env.unauthenticatedContext().firestore();

/** Stores a profile directly, bypassing the rules. */
async function seed(code, uid, overrides = {}) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'profiles', code), {
      ...profile(uid, overrides),
      updatedAt: new Date('2026-11-24T00:00:00Z'),
    });
  });
}

test('signed-out users cannot read or write anything', async () => {
  await seed('ABC123', 'alice');
  await assertFails(getDoc(doc(anon(), 'profiles', 'ABC123')));
  await assertFails(setDoc(doc(anon(), 'profiles', 'ZZZ999'), profile('x')));
});

test('a player can create their own profile', async () => {
  await assertSucceeds(setDoc(doc(db('alice'), 'profiles', 'ABC123'), profile('alice')));
});

test('a profile cannot claim another player as its owner', async () => {
  await assertFails(setDoc(doc(db('mallory'), 'profiles', 'ABC123'), profile('alice')));
});

test('friend codes must be 6 uppercase letters or digits', async () => {
  for (const bad of ['abc123', 'ABC12', 'ABC1234', 'ABC-12']) {
    await assertFails(setDoc(doc(db('alice'), 'profiles', bad), profile('alice')));
  }
});

test('extra or missing fields are rejected', async () => {
  const extra = { ...profile('alice'), bio: 'hello' };
  await assertFails(setDoc(doc(db('alice'), 'profiles', 'ABC123'), extra));
  const { badgeCount, ...missing } = profile('alice');
  await assertFails(setDoc(doc(db('alice'), 'profiles', 'ABC123'), missing));
});

test('field values are validated', async () => {
  const bad = [
    { nickname: 'x' },
    { nickname: 'a'.repeat(25) },
    { avatar: '' },
    { totalXp: -1 },
    { totalXp: 2000000 },
    { totalXp: 'lots' },
    { weeklyXp: 500, totalXp: 100 },
    { weekKey: 'this week' },
    { streak: 5000 },
    { completed: 5000 },
    { badgeCount: 999 },
    { updatedAt: new Date('2020-01-01') },
  ];
  for (const overrides of bad) {
    await assertFails(
      setDoc(doc(db('alice'), 'profiles', 'ABC123'), profile('alice', overrides)),
      `should reject ${JSON.stringify(overrides)}`,
    );
  }
});

test('nickname length counts characters, not bytes (Korean nicknames)', async () => {
  const ref = (code) => doc(db('alice'), 'profiles', code);
  await assertSucceeds(setDoc(ref('ABC123'), profile('alice', { nickname: '가'.repeat(24) })));
  await assertFails(setDoc(ref('ABD123'), profile('alice', { nickname: '가'.repeat(25) })));
});

test('anyone signed in can look up a profile by code', async () => {
  await seed('ABC123', 'alice');
  const snap = await assertSucceeds(getDoc(doc(db('bob'), 'profiles', 'ABC123')));
  if (snap.data().nickname !== '용감한 개구리') throw new Error('unexpected data');
  await assertFails(getDoc(doc(db('bob'), 'profiles', 'not-a-code')));
});

test('only the owner can update or delete a profile', async () => {
  await seed('ABC123', 'alice');
  const next = profile('alice', { totalXp: 250, weeklyXp: 100 });
  await assertFails(setDoc(doc(db('mallory'), 'profiles', 'ABC123'), next));
  await assertFails(deleteDoc(doc(db('mallory'), 'profiles', 'ABC123')));
  await assertSucceeds(setDoc(doc(db('alice'), 'profiles', 'ABC123'), next));
  await assertSucceeds(deleteDoc(doc(db('alice'), 'profiles', 'ABC123')));
});

test('ownership cannot be handed to someone else', async () => {
  await seed('ABC123', 'alice');
  await assertFails(
    setDoc(doc(db('alice'), 'profiles', 'ABC123'), profile('mallory')),
  );
});

test('total XP never goes down and cannot jump absurdly', async () => {
  await seed('ABC123', 'alice', { totalXp: 1000, weeklyXp: 100 });
  const ref = () => doc(db('alice'), 'profiles', 'ABC123');
  await assertFails(setDoc(ref(), profile('alice', { totalXp: 900, weeklyXp: 50 })));
  await assertFails(setDoc(ref(), profile('alice', { totalXp: 5000, weeklyXp: 100 })));
  await assertSucceeds(setDoc(ref(), profile('alice', { totalXp: 1500, weeklyXp: 600 })));
});

test('weekly XP only resets when the week changes', async () => {
  await seed('ABC123', 'alice', { totalXp: 1000, weeklyXp: 300 });
  const ref = () => doc(db('alice'), 'profiles', 'ABC123');
  // Same week: cannot go down.
  await assertFails(setDoc(ref(), profile('alice', { totalXp: 1000, weeklyXp: 10 })));
  // Cannot move back to an earlier week.
  await assertFails(
    setDoc(ref(), profile('alice', { totalXp: 1000, weeklyXp: 10, weekKey: '2026-11-16' })),
  );
  // A new week starts low.
  await assertSucceeds(
    setDoc(ref(), profile('alice', { totalXp: 1020, weeklyXp: 20, weekKey: '2026-11-30' })),
  );
});

test('leaderboard queries need a limit of at most 1000', async () => {
  await seed('AAA111', 'a', { weeklyXp: 10 });
  await seed('BBB222', 'b', { weeklyXp: 30 });
  await seed('CCC333', 'c', { weeklyXp: 20 });
  const col = collection(db('bob'), 'profiles');
  const board = (...extra) =>
    query(col, where('weekKey', '==', WEEK), orderBy('weeklyXp', 'desc'), ...extra);

  const top = await assertSucceeds(getDocs(board(limit(20))));
  const ranked = top.docs.map((d) => d.data().weeklyXp);
  if (JSON.stringify(ranked) !== JSON.stringify([30, 20, 10])) {
    throw new Error(`unexpected order ${ranked}`);
  }
  await assertFails(getDocs(board()));
  await assertFails(getDocs(board(limit(5000))));

  const ahead = query(col, where('weekKey', '==', WEEK), where('weeklyXp', '>', 15), limit(1000));
  const count = await assertSucceeds(getCountFromServer(ahead));
  if (count.data().count !== 2) throw new Error(`unexpected count ${count.data().count}`);
});

test('nothing outside /profiles is accessible', async () => {
  await assertFails(setDoc(doc(db('alice'), 'friends', 'ABC123'), { a: 1 }));
  await assertFails(getDoc(doc(db('alice'), 'users', 'alice')));
  await assertFails(getDocs(query(collection(db('alice'), 'secrets'), limit(5))));
});
