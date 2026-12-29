# Tuber 🥔

Rides from your favorite people. Link your phones with a QR code, and anyone in the party can ask the others for a ride.
Whoever accepts sees where to go, and the person waiting watches the car approach.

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
6. Request a ride and finish it, to try everything once.

If Tuber can't reach iCloud although the phone is online, give a new container a few minutes. After that, look for "iCloud" in
Xcode's console, which shows what iCloud really said.

### TestFlight

TestFlight gets Tuber onto phones that you can't connect to your Mac. Its builds use a different iCloud database than the ones from
Xcode, so everyone in a party needs the same kind.

1. Before the first build, do step 6 above with one from Xcode, which teaches the development database what Tuber stores. If you
   can only connect one iPhone, let it scan the code of a simulator that is signed in to another iCloud account. Then choose
   *Deploy Schema Changes* in the [CloudKit Console](https://icloud.developer.apple.com).
2. In Xcode, choose *Any iOS Device* at the top of the window and *Product > Archive*, then press *Distribute App* and choose
   *App Store Connect*.
3. Invite people under *TestFlight* in [App Store Connect](https://appstoreconnect.apple.com). Apple reviews the first build before
   anyone outside your team can install it, which usually takes a day.

Builds from TestFlight stop working after 90 days, and builds from Xcode within a year. Install a new one before that.

## Good to know

- Whoever shows the first code starts the party, and is the only one who can add people to it.
- A code works for anyone with Tuber until the party ends, so only show it to people you'd like to ride with.
- A request goes to everyone in the party. The first one to accept gets it.
- Nobody can see where you are, except during a ride: from asking or accepting until one of you confirms the pickup. A ride that
  everyone forgets about ends after three hours.
- During a ride, the others can follow you even while you use another app or your phone is locked, but not after you swipe Tuber
  away in the app switcher. Alerts arrive either way.

## How it works

There is no server to run. Phones can't reach each other directly when they are miles apart or asleep, so iCloud passes everything on.
The party lives in the storage of whoever started it, in a record zone that they share with the others. The QR code is a link to it.
Each person has at most three records there, whose contents are encrypted:

| Record     | Holds                        | Changes                                                                |
| ---------- | ---------------------------- | ---------------------------------------------------------------------- |
| `Member`   | Their name                   | When they join or fix a typo                                           |
| `Ride`     | Their latest request         | Only if nobody else changed it first, so two drivers can't both accept |
| `Position` | Where they are, for one ride | Every three seconds during a ride, and erased afterwards               |

A phone reads the whole zone every three seconds during a ride or until it is linked, and every 15 seconds while Tuber is just open.
When a `Ride` changes, iCloud alerts everyone else, and `NotificationService` fills in who and what.

- `TuberKit` has the rules, the syncing and the CloudKit code.
- `Tuber` has the screens, the location and the camera.

The tests run several phones against a simulated iCloud, with races, lost connections and phones that iOS puts to sleep:

```sh
cd TuberKit && swift test
```
