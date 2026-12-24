import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/app.dart';
import 'package:tayar/boot.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/platform/push.dart';
import 'package:tayar/platform/signal.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    runApp(ProviderScope(overrides: await boot(), child: const _Tayar()));
  } on Object catch (e) {
    // The core could not open its file, or is not in this build. Say so: a
    // blank screen says nothing.
    runApp(_Failed('$e'));
  }
}

class _Tayar extends ConsumerWidget {
  const _Tayar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref
      ..watch(pushProvider)
      ..watch(mapKeeperProvider)
      ..watch(signalProvider);
    return const TayarApp();
  }
}

/// There is no core to word it.
class _Failed extends StatelessWidget {
  const _Failed(this.why);

  final String why;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: MadarTheme.light(),
    darkTheme: MadarTheme.dark(),
    home: MadarPageScaffold(
      body: ErrorState(
        message: why,
        retryLabel: 'جرّب تاني · Try again',
        onRetry: main,
      ),
    ),
  );
}
