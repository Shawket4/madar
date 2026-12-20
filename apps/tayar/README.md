# Tayar by Madar

The delivery rider's app. A rider may carry for many shops: they go online,
accept an order, see the branch to pick it up from and the customer to take it
to, collect the money, and hand the cash in at the branch.

**It runs on mock data.** No server, no other Madar app involved. The plan for
connecting it (backend, till, dashboards) is `Specs/TAYAR_PLAN_2026-12-18.md`
in the Madar brain.

    flutter run                        # any 01… number, then any 6 digits
    flutter test                       # the ride, the words, every screen
    flutter test test/screens_test.dart --dart-define=MADAR_RENDER=true   # PNGs in build/shots

| Where | What |
|---|---|
| `lib/data/backend.dart` | Everything the app asks of a server. The real one implements this. |
| `lib/data/mock_backend.dart`, `mock_data.dart` | The pretend server and its invented shops and people |
| `lib/state/providers.dart` | Riverpod state |
| `lib/map.dart`, `lib/way.dart` | Google's map in Madar's ink; the road ahead and the rider on it |
| `lib/screens/` | Sign-in, Orders, one order, Cash, History, Settings |
| `lib/words.dart` | English and Arabic; they move to madar-core's `i18n.rs` with the real backend |

Demo timing (first offer 4 s after going online, 45 s to answer, 40 s for the
shop to prepare) is at the top of `mock_backend.dart`.

## Map and directions

Directions opens Tayar's own map (`google_maps_flutter`): the road to the stop,
and the rider moving along it from the phone's GPS. There is no turn-by-turn
voice; "Open Google Maps" under the map hands over to Google's app for that.

1. `cp maps.example.xcconfig maps.xcconfig` and put the keys in. The file is
   git-ignored; this repository is public, so a key is never committed.
2. In Google Cloud, enable the **Maps SDK** for each platform and allow it on
   the key. Lock each key to `com.madar.tayar` (and, on Android, the signing
   certificate).

Without a key there is no map, and Directions opens Google Maps instead.

The road comes from **OSRM**, which needs no key. For now the app asks OSRM's
public demo server. That is for light testing **on the mock data only**: one
question a second, no guarantees, it logs the points it is sent, and its credit
line has to stay. Before real orders the app must ask Madar's backend, which
already has an OSRM server of its own. To try another server:

    flutter run --dart-define=TAYAR_OSRM=http://localhost:5000

OSRM plans for cars and knows nothing of live traffic. One road is asked for
when the map opens, and another when the rider goes more than 70 m off it, at
most every 5 s. No straight line is ever drawn: the old road stays until the new
one comes. With no road at all (no signal, server down) there is no line, and
the screen says it is still finding one.

### Keys for the rest of the team

GitHub secrets are for GitHub's own builds: nobody can read one back, so a
teammate cannot copy a key from there. Each person needs their own
`maps.xcconfig`:

| Name | Where a teammate gets it |
|---|---|
| `TAYAR_MAPS_KEY_IOS` | From the owner, through a password manager |
| `TAYAR_MAPS_KEY_ANDROID` | The same, after the owner adds that person's SHA-1 to the key |

The SHA-1 of a computer's debug builds (each computer has its own):

    keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android | grep SHA1

A workflow that builds Tayar writes the file from the secrets first. No workflow
does yet:

    - name: Tayar's map keys
      working-directory: apps/tayar
      env:
        IOS: ${{ secrets.TAYAR_MAPS_KEY_IOS }}
        ANDROID: ${{ secrets.TAYAR_MAPS_KEY_ANDROID }}
      run: |
        printf 'TAYAR_MAPS_KEY_IOS = %s\nTAYAR_MAPS_KEY_ANDROID = %s\n' \
          "$IOS" "$ANDROID" > maps.xcconfig
