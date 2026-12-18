import 'package:app_update/src/engine.dart';

/// The helper starts a new build with this after an install at close: start
/// the core (which writes the boot marker) and exit, never showing a window.
const String verifyBootArg = '--madar-verify-boot';

/// Runs one whole update with no window: check, download and hand off as at
/// close. The release gate drives the PREVIOUS stable build with it on a
/// Windows runner, so the update code that runs is the shipped one.
const String selftestArg = '--madar-update-selftest';

/// With [selftestArg]: hand off as "Restart now" instead.
const String selftestRestartArg = '--restart';

/// Whether this start is a headless one ([runHeadlessUpdate], not the app).
bool isHeadlessUpdateStart(List<String> args) =>
    args.contains(verifyBootArg) || args.contains(selftestArg);

/// Run a headless start and return the process exit code. [boot] starts the
/// core and configures the updater, which writes the boot marker.
///
/// Codes: 0 done; 3 nothing to install; 4 not staged; 5 the helper did not
/// start; 6 the core did not start.
Future<int> runHeadlessUpdate(
  List<String> args,
  Future<UpdateEngine> Function() boot,
) async {
  final UpdateEngine engine;
  try {
    engine = await boot();
  } on Object {
    return 6;
  }
  if (!args.contains(selftestArg)) return 0;
  engine.log('selftest start');
  var s = await engine.check();
  if (s.state != 'available' && !s.isReady) {
    engine.log('selftest: nothing to install (${s.state} ${s.detail ?? ''})');
    return 3;
  }
  if (!s.isReady) s = await engine.download();
  if (!s.isReady) {
    engine.log('selftest: not staged (${s.state} ${s.detail ?? ''})');
    return 4;
  }
  final error = engine.apply(restart: args.contains(selftestRestartArg));
  engine.log('selftest: hand-off ${error ?? 'started'}');
  return error == null ? 0 : 5;
}
