/// Windows over-the-air updates for the Madar Flutter apps.
///
/// Each app adapts its own bridge to `UpdateEngine` (the core's
/// `update_*` methods), builds one `UpdateController` under an
/// `UpdateScope`, wraps its app in `UpdateOverlay` and puts
/// `UpdateSettingsSection` in its settings. A start with an update argument
/// (`isHeadlessUpdateStart`) runs `runHeadlessUpdate` instead of the app.
library;

export 'src/controller.dart';
export 'src/engine.dart';
export 'src/headless.dart';
export 'src/identity.dart';
export 'src/scope.dart';
export 'src/widgets.dart';
