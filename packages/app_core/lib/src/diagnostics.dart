import 'package:flutter/widgets.dart';

/// Why the diagnostic screen was opened: the `capture` word the dump's
/// manifest records (`shortcut`, `gesture`, `boot_failure`, `crash_loop`) and,
/// for a crash loop, how many boots in a row did not finish.
@immutable
class DiagRequest {
  const DiagRequest(this.capture, {this.unfinishedBoots = 0});

  final String capture;
  final int unfinishedBoots;
}

/// The one switch into the diagnostic screen. App-global like
/// `MadarKeyLegend.always`: it is flipped from places with no core or no
/// provider container (a launch shortcut, the boot-failure screen, the
/// sign-in screen's hidden corner), and the app's root swaps to the screen
/// while it holds a request.
abstract final class DiagnosticsLauncher {
  static final ValueNotifier<DiagRequest?> request = ValueNotifier(null);

  // ignore: use_setters_to_change_properties — reads as the act it is.
  static void open(DiagRequest why) => request.value = why;

  static void close() => request.value = null;
}

/// The hidden way in from the sign-in, lock and activation screens: seven taps
/// within three seconds on the empty top corner where the page starts.
/// Nothing on screen shows it is there.
class DiagnosticsCorner extends StatefulWidget {
  const DiagnosticsCorner({required this.child, super.key});

  final Widget child;

  static const taps = 7;
  static const within = Duration(seconds: 3);

  @override
  State<DiagnosticsCorner> createState() => _DiagnosticsCornerState();
}

class _DiagnosticsCornerState extends State<DiagnosticsCorner> {
  final _times = <DateTime>[];

  void _tap() {
    final now = DateTime.now();
    _times
      ..add(now)
      ..removeWhere((t) => now.difference(t) > DiagnosticsCorner.within);
    if (_times.length >= DiagnosticsCorner.taps) {
      _times.clear();
      DiagnosticsLauncher.open(const DiagRequest('gesture'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        PositionedDirectional(
          top: 0,
          start: 0,
          width: 48,
          height: 48,
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _tap,
            ),
          ),
        ),
      ],
    );
  }
}
