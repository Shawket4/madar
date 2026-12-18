import 'package:flutter/widgets.dart';

/// Disposes [controller] when this leaves the tree, and not a moment sooner.
///
/// For a sheet whose field's controller is made by the function that opens it.
/// Disposing after the sheet's future (or on a timer after it) is wrong in a
/// panel: opening another page from the sheet completes that future while the
/// sheet's field is still being built, and a disposed controller there throws
/// ("used after being disposed": renaming a held order, then Assign table).
/// The sheet's own subtree is what knows when the field is really gone.
class DisposesController extends StatefulWidget {
  const DisposesController({
    required this.controller,
    required this.child,
    super.key,
  });

  final TextEditingController controller;
  final Widget child;

  @override
  State<DisposesController> createState() => _DisposesControllerState();
}

class _DisposesControllerState extends State<DisposesController> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
