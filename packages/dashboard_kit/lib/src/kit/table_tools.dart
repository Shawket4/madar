/// Where a page's one table puts its "Columns" button: the end of the page's
/// search and filters row (the web's `table-tools.tsx`). The page offers the
/// place, the tables ask for it; with several asking, nobody could tell whose
/// button it is, so none gets it.
library;

import 'package:flutter/widgets.dart';

class DashTableToolsController extends ChangeNotifier {
  final Map<Object, WidgetBuilder> _asking = {};
  bool _scheduled = false;
  bool _disposed = false;

  /// The one table asking, or null.
  Object? get only => _asking.length == 1 ? _asking.keys.single : null;
  WidgetBuilder? get _button =>
      _asking.length == 1 ? _asking.values.single : null;

  /// [table] wants [button] in the page's row (null: it no longer does).
  void ask(Object table, WidgetBuilder? button) {
    final had = _asking.containsKey(table);
    if (button == null) {
      if (!had) return;
      _asking.remove(table);
    } else {
      _asking[table] = button;
    }
    if (_scheduled) return;
    _scheduled = true;
    // Tables ask while they are built: the row hears of it after the frame.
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

/// Offers the place, when the page has a search and filters row ([offered]).
class DashTableTools extends StatefulWidget {
  const DashTableTools({required this.offered, required this.child, super.key});
  final bool offered;
  final Widget child;

  static DashTableToolsController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ToolsScope>()?.controller;

  @override
  State<DashTableTools> createState() => _DashTableToolsState();
}

class _DashTableToolsState extends State<DashTableTools> {
  final _controller = DashTableToolsController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ToolsScope(
    controller: widget.offered ? _controller : null,
    child: widget.child,
  );
}

class _ToolsScope extends InheritedWidget {
  const _ToolsScope({required this.controller, required super.child});
  final DashTableToolsController? controller;

  @override
  bool updateShouldNotify(_ToolsScope old) => controller != old.controller;
}

/// The place itself; nothing until one table asks.
class DashTableToolsSlot extends StatelessWidget {
  const DashTableToolsSlot({super.key});

  @override
  Widget build(BuildContext context) {
    final tools = DashTableTools.maybeOf(context);
    if (tools == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) =>
          tools._button?.call(context) ?? const SizedBox.shrink(),
    );
  }
}
