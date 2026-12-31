# Tuber 🥔

Rides from your favorite people. Link your phones with a QR code, and anyone in the party can ask the others for a ride, or offer them
one. Whoever drives sees where to go, and the person waiting watches the car approach and hears when it's there. Afterwards, they can pay
for the ride in tubles, which buy favors.

[![Alex asks for a ride, Sam accepts and drives over, and Alex pays in tubles, which Sam cashes in for dinner](docs/tuber.webp)](docs/tuber.mp4)

[Watch it as a video](docs/tuber.mp4) to pause or go back.

## Setting it up

You need:

- Xcode 26 or later, and at least as new as the iOS on your iPhones
- A paid [Apple Developer Program](https://developer.apple.com/programs/) membership, which iCloud and push notifications require
- iPhones with iOS 26 or later, each signed in to its own iCloud account

Then:

1. Sign in to Xcode with your developer account under *Xcode > Settings*, and put your team ID in `Config.xcconfig`.
2. Open `Tuber.xcodeproj`, connect an iPhone, and choose it and the `Tuber` scheme at the top of the window. The first time, the
   iPhone wants you to turn on Developer Mode under *Settings > Privacy & Security*.
3. Under *Signing & Capabilities*, check that the iCloud container is ticked for both the `Tuber` and the `NotificationService`
   target. If it's red, press the refresh button below the list, which creates it. If it isn't there, add it with the + button:
   `iCloud.` followed by the `APP_ID` from `Config.xcconfig`.
4. Press Run. Then connect the other iPhone and run Tuber there as well.
5. Enter your names, then scan the code on one phone with the other.
6. Give the party a name, request a ride and finish it, then pay for it and ask for a favor in return, to try everything once.

If Tuber can't reach iCloud although the phone is online, give a new container a few minutes. After that, look for "iCloud" in
Xcode's console, which shows what iCloud really said.

### TestFlight

TestFlight gets Tuber onto phones that you can't connect to your Mac. Its builds use a different iCloud database than the ones from
Xcode, so everyone in a party needs the same kind.

1. Before the first build, do step 6 above with one from Xcode, which teaches the development database what Tuber stores. If you
   can only connect one iPhone, let it scan the code of a simulator that is signed in to another iCloud account. Then choose
   *Deploy Schema Changes* in the [CloudKit Console](https://icloud.developer.apple.com). Do the same again before the first build
   of a version that stores something new, or saving that fails.
2. In Xcode, choose *Any iOS Device* at the top of the window and *Product > Archive*, then press *Distribute App* and choose
   *App Store Connect*.
3. Invite people under *TestFlight* in [App Store Connect](https://appstoreconnect.apple.com). Apple reviews the first build before
   anyone outside your team can install it, which usually takes a day.

Builds from TestFlight stop working after 90 days, and builds from Xcode within a year. Install a new one before that.

## Good to know

- Whoever starts a party can show its invitation code. Anyone in the party can change its name.
- You can be in several parties, and switch between them by tapping the name of the party at the top of the map. Alerts arrive from all
  of them, but you can only be in one ride at a time.
- The invitation link in a code can be forwarded and works until the party ends. Party members can read and change the party's
  shared iCloud records, so share the code with people you trust.
- A request or an offer goes to everyone in the party. The first one to accept gets it. An offer stands for half an hour.
- Tubles aren't worth anything outside the party. Whoever took a ride decides what it was worth, and paying for it costs them nothing.
  Asking for a favor does, unless the answer is no. The app shows the details to the two people involved. The party's iCloud data
  includes the full favor record.
- Each party has its own money, and anyone in it can change what it's called.
- Tuber shares your location with the party from when you ask for, offer or accept a ride until it ends. A ride that everyone
  forgets about ends after three hours. The last position is cleared on the next successful sync after the ride ends or you turn
  off precise location access.
- Tuber keeps a history of who picked up whom, when, and how long that took, but not where. Everyone in the party can see it.
- Everyone in a party needs the same version of Tuber. Different ones may not see each other's requests.
- During a ride, location updates continue while you use another app or your phone is locked. Swiping Tuber away stops updates.
  Alerts arrive either way.

## Help and privacy

If Tuber can't reach iCloud, check that you're online and signed in to iCloud in Settings, with iCloud Drive on. If alerts don't arrive or
nobody can see where to find you, allow notifications and precise location for Tuber there.

For anything else, [open an issue](https://github.com/tneely/tuber/issues) or, if it's personal, email
[tneely417@gmail.com](mailto:tneely417@gmail.com). The [privacy policy](PRIVACY.md) says what Tuber stores, where, and how to delete it.

## How it works

There is no server to run. Phones can't reach each other directly when they are miles apart or asleep, so iCloud passes everything on.
Each party lives in the storage of whoever started it, in a record zone that they share with the others. The QR code is a link to it.
The contents of its records are encrypted:

| Record     | One per | Holds                         | Changes                                                               |
| ---------- | ------- | ----------------------------- | --------------------------------------------------------------------- |
| `Party`    | Party   | Its name, and its money's     | When someone renames either                                           |
| `Member`   | Person  | Their name                    | When they join or fix a typo                                          |
| `Ride`     | Person  | Their latest request or offer | Only if nobody else changed it first, so two people can't both accept |
| `Position` | Person  | Where they are, for one ride  | Every three seconds during a ride, and erased afterwards              |
| `Trip`     | Pickup  | Who picked up whom, and when  | Never                                                                 |
| `Payment`  | Pickup  | What the ride was worth       | Never                                                                 |
| `Favor`    | Favor   | Who wants what, for how much  | Once, when it's answered or withdrawn                                 |

A phone asks what's new in each party every three seconds during a ride or until it is linked, and every 15 seconds while Tuber is just
open.
When a `Ride`, a `Payment` or a `Favor` changes, iCloud alerts everyone else, and `NotificationService` fills in who and what.

- `TuberKit` has the rules, the syncing and the CloudKit code.
- `Tuber` has the screens, the location and the camera.

The tests run several phones against a simulated iCloud, with races, lost connections and phones that iOS puts to sleep:

```sh
cd TuberKit && swift test
```

## License

[MIT](LICENSE)
