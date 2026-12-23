/// The page's foot: a strip under what scrolls, where a `DashSaveBar` written
/// anywhere in the page shows. It takes its own height, so it never lies over
/// a field (the one with the error least of all).
library;

import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../foundation/tokens.dart';

class DashFootController extends ChangeNotifier {
  final List<(Object, WidgetBuilder)> _bars = [];
  bool _scheduled = false;
  bool _disposed = false;

  WidgetBuilder? get _bar => _bars.isEmpty ? null : _bars.last.$2;

  /// [owner]'s bar as it now is; null takes it away.
  void show(Object owner, WidgetBuilder? bar) {
    final at = _bars.indexWhere((b) => identical(b.$1, owner));
    if (bar == null) {
      if (at < 0) return;
      _bars.removeAt(at);
    } else if (at < 0) {
      _bars.add((owner, bar));
    } else {
      _bars[at] = (owner, bar);
    }
    if (_scheduled) return;
    _scheduled = true;
    // A bar speaks while its page is built: the foot follows it.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        if (!_disposed) notifyListeners();
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// [child] over the foot.
class DashFootHost extends StatefulWidget {
  const DashFootHost({required this.gutter, required this.child, super.key});
  final double gutter;
  final Widget child;

  static DashFootController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FootScope>()?.controller;

  @override
  State<DashFootHost> createState() => _DashFootHostState();
}

class _DashFootHostState extends State<DashFootHost> {
  final _controller = DashFootController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _FootScope(
    controller: _controller,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: widget.child),
        ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final bar = _controller._bar;
            if (bar == null) return const SizedBox.shrink();
            return Padding(
              padding: EdgeInsets.fromLTRB(
                widget.gutter,
                Space.sm,
                widget.gutter,
                Space.md,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: DashMetrics.pageReading,
                  ),
                  child: bar(context),
                ),
              ),
            );
          },
        ),
      ],
    ),
  );
}

class _FootScope extends InheritedWidget {
  const _FootScope({required this.controller, required super.child});
  final DashFootController controller;

  @override
  bool updateShouldNotify(_FootScope old) => controller != old.controller;
}
