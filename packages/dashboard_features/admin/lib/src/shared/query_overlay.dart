/// A dialog or a panel the address holds (`?new=branch`, `?versions=true`): it
/// opens when the address asks for it, and closing it takes that out again.
library;

import 'package:flutter/widgets.dart';

import 'url_params.dart';

class QueryOverlay extends StatefulWidget {
  const QueryOverlay({
    required this.param,
    required this.open,
    required this.child,
    this.clears = const [],
    this.enabled = true,
    super.key,
  });

  final String param;

  /// Shows it; done when it has closed.
  final Future<void> Function(BuildContext context, String value) open;

  /// Other parameters that go with it.
  final List<String> clears;

  /// Not this person's, or not known yet: the address is left as it is.
  final bool enabled;
  final Widget child;

  @override
  State<QueryOverlay> createState() => _QueryOverlayState();
}

class _QueryOverlayState extends State<QueryOverlay> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final value = context.queryParam(widget.param);
    if (value != null && widget.enabled && !_open) {
      _open = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;
        final here = context.pageUri.path;
        await widget.open(context, value);
        _open = false;
        // It may have led to another page (a new branch opens its own).
        if (!context.mounted || context.pageUri.path != here) return;
        if (context.queryParam(widget.param) != null) {
          context.setQueryParams({
            widget.param: null,
            for (final c in widget.clears) c: null,
          });
        }
      });
    }
    return widget.child;
  }
}
