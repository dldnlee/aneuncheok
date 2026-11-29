# Firebase backend for friends and rankings

Config for the online version of the friends and weekly leaderboard features. The
app does not use it yet: it still runs on `DemoSocialRepository`. Nothing here
touches the Flutter build.

| File | What it is |
| --- | --- |
| `firestore.rules` | Security rules for the `profiles` collection |
| `firestore.indexes.json` | Index for the weekly leaderboard query |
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

## Deploy (needs a Firebase project and login)

```sh
cd firebase
npx firebase deploy --only firestore:rules,firestore:indexes --project <project-id>
```

Create the Firestore database first. Its location cannot be changed afterwards;
`asia-northeast3` (Seoul) is the natural choice for Korean users.
