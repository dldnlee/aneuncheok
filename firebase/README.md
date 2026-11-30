# Firebase backend for friends and rankings

Config for the online version of the friends and weekly leaderboard features.
The app talks to it through `FirebaseSocialRepository`
(`lib/social/firebase_social_repository.dart`), but only when it is built with
`--dart-define=ONLINE_SOCIAL=true`. By default it still runs on the labeled demo
players.

| File | What it is |
| --- | --- |
| `firestore.rules` | Security rules for the `profiles` collection |
| `firestore.indexes.json` | Two indexes: the weekly top list, and the "players ahead of me" count |
| `firebase.json` | Points the CLI at the two files above, sets up the emulator |
| `test/rules.test.js` | Rules tests, run against the local Firestore emulator |

## Data model

One document per player at `profiles/{friendCode}`:

| Field | Notes |
| --- | --- |
| `ownerUid` | Firebase anonymous-auth uid of the owner. Only the owner can change or delete it |
| `nickname`, `avatar` | Generated from fixed word and emoji lists. No free text |
| `totalXp`, `weeklyXp`, `weekKey` | `weekKey` is the Monday of the week, `YYYY-MM-DD`. The weekly board only lists the current week |
| `streak`, `completed`, `badgeCount` | Game stats |
| `updatedAt` | Must be the server time |

The friends list is not stored on the server. The app keeps the codes on the device.

## Rules in one paragraph

Signed-in players can read any profile by code and can list profiles with a limit
of at most 1000 (so counts such as "players ahead of me" cap at 1000). They can
create and update only their own profile. XP never decreases, cannot jump by more
than 3000 in one write, and weekly XP only resets when the week changes. These
rules make cheating harder but cannot stop it; real anti-cheat needs server-side
checks.

## Run the tests

Needs Node and Java 21+. The first run downloads the Firestore emulator.

```sh
cd firebase
npm install
npm test
```

## Connect the app (Android)

1. In the Firebase console (Project settings > Your apps > Android app
   `com.eunwon.aneuncheok`) download `google-services.json` and save it as
   `android/app/google-services.json`. It is git-ignored because this repo is
   public; `google-services.json.example` shows the shape. Also restrict its API
   key in Google Cloud console > APIs & Services > Credentials (Android app
   `com.eunwon.aneuncheok` plus your signing SHA-1, and only the Firebase APIs).
2. Turn on Authentication > Sign-in method > Anonymous, create the Firestore
   database, and deploy the rules and index (below).
3. Run or build with the switch on:

   ```sh
   flutter run --dart-define=ONLINE_SOCIAL=true
   flutter build appbundle --release --dart-define=ONLINE_SOCIAL=true
   ```

If Firebase cannot start (for example the file is missing), the app falls back to
the demo players, which stay labeled "🧪 데모 모드". iOS and web always use the demo
players for now (they need their own Firebase config).

**Do not ship with the switch on yet.** Still missing, in this order: an opt-in
screen (today every app start publishes the nickname, avatar and stats), a
"delete my online profile" button, the privacy policy and the Play Data safety
update, and a decision on under-14 users. A reinstall gives a player a new friend
code and a new anonymous id, so the old profile stays behind; consider cleaning up
profiles that have not been updated for a while.

## Deploy (needs a Firebase project and login)

```sh
cd firebase
npx firebase deploy --only firestore:rules,firestore:indexes --project <project-id>
```

Create the Firestore database first. Its location cannot be changed afterwards;
`asia-northeast3` (Seoul) is the natural choice for Korean users (this project uses it).

After deploying, a new index can take several minutes before queries that need it
work, even once the console lists it as ready. Until then a query fails with
`FAILED_PRECONDITION ... currently building`. The emulator and the unit tests do
not check indexes, so test new queries against the real project.
