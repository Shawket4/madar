# Tayar by Madar: the riders' phone app

What a shop's own rider carries: the list of their stops, one order with the call and the money, the way on a map that works
with no signal, a word at each door, and what to bring the cashier. A phone is connected by one scan of the code on the till.

| What | Where |
|---|---|
| Screens, providers, router | `lib/screens`, `lib/widgets`, `lib/providers.dart`, `lib/app.dart` |
| The map | `lib/map`: `way.dart` follows the road, `ink.dart` is the look, `live_map.dart` draws, `ride.dart` joins GPS and road |
| The start, pushes, the vault, the phone itself | `lib/boot.dart`, `lib/platform` |
| Every figure and every word | the Rust core: `madar-core/src/tayar.rs`, `i18n_tayar.rs`, through `packages/rust_bridge_tayar` |

    flutter test                                                          # no phone, no Rust
    flutter run --dart-define=MADAR_API=http://10.0.2.2:8181              # without it the app talks to PRODUCTION
    python3 tool/map_glyphs.py   # the letters of the map, again when the kit's fonts change
    python3 tool/icons.py        # the icons and the start screen

- **Android builds need a JDK 21** (`JAVA_HOME`): the map's plugin is compiled for it. Gradle stays at 8.14: Cargokit, which builds
  the Rust core, does not run on Gradle 9.
- **An iPhone build by hand** (CI does it itself): first `export FLUTTER_XCODE_GCC_PREPROCESSOR_DEFINITIONS='$(inherited)
  BYPASS_PERMISSION_LOCATION_ALWAYS=1'` (one line). It leaves the API for "always" out of geolocator, which this app never asks for.
- **The demo** ("Try it without a shop") needs no server, no GPS and no network: its few streets are `assets/map/demo.pmtiles`.
- **The map** of a branch is one PMTiles file the server hands out; the phone fetches it once. Streets are © OpenStreetMap
  contributors (ODbL), cut from Protomaps' build. No key anywhere.
- **Firebase is optional.** `android/app/google-services.json` and `ios/Runner/GoogleService-Info.plist` (project `dawam-by-madar`,
  app id `com.madar.tayar`) are git-ignored; without them everything works and no push comes.
- **Releases**: tag `tayar-vX.Y.Z`, see `.github/workflows/tayar-release.yml`.
