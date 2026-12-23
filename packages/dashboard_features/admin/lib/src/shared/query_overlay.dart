/// A dialog or a panel the address holds (`?new=branch`, `?versions=true`): it
/// opens when the address asks for it, closing it takes that out again, and it closes when the address
/// moves on.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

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

  /// Shows it; done when it has closed, with the page it led to (a new branch
  /// opens its own), or null to stay.
  final Future<String?> Function(BuildContext context, String value) open;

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
  NavigatorState? _navigator;

  @override
  Widget build(BuildContext context) {
    final value = context.queryParam(widget.param);
    if (value != null && widget.enabled && !_open) {
      _open = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;
        _navigator = Navigator.of(context, rootNavigator: true);
        final to = await widget.open(context, value);
        _open = false;
        _navigator = null;
        if (!context.mounted) return;
        if (to != null) {
          context.go(to);
        } else if (context.queryParam(widget.param) != null) {
          context.setQueryParams({
            widget.param: null,
            for (final c in widget.clears) c: null,
          });
        }
      });
    }
    // The address moved on (Back, a link): it closes with it.
    if (value == null) {
      if (_navigator case final navigator?) {
        _navigator = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          // Saving or not: what it was about is no longer on screen.
          if (navigator.mounted) navigator.popUntil((r) => r.isFirst);
        });
      }
    }
    return widget.child;
  }
}
