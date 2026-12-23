/// The shell's half of the kit, mounted once above every page: where a link
/// goes and the branches the top bar offers. (What the top bar shows and the
/// leave question are `shell_hooks.dart`.) Without one, in a widget pumped
/// alone, a link goes nowhere and a branch picker waits.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// A branch as the kit's parts name it.
@immutable
class DashBranch {
  const DashBranch({required this.id, required this.name});
  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is DashBranch && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// The branches the top bar offers on this page, and how to pick one (the
/// web's `usePickableBranches`).
@immutable
class DashBranchChoices {
  const DashBranchChoices({
    this.branches = const [],
    this.onPick,
    this.loading = false,
    this.errorMessage,
    this.onRetry,
    this.retrying = false,
    this.single = false,
  });

  final List<DashBranch> branches;

  /// Sets the top bar's branch.
  final ValueChanged<String>? onPick;

  /// The list, or what the person may do, is not known yet.
  final bool loading;

  /// The list failed and nothing is held, in words.
  final String? errorMessage;
  final VoidCallback? onRetry;
  final bool retrying;

  /// The person works at one branch (and isn't the owner): the top bar is
  /// about to say it, so there is nothing to ask.
  final bool single;

  /// Same list, same state; the callbacks may be fresh closures.
  bool sameAs(DashBranchChoices o) =>
      listEquals(o.branches, branches) &&
      o.loading == loading &&
      o.errorMessage == errorMessage &&
      o.retrying == retrying &&
      o.single == single;
}

class DashKitHost extends InheritedWidget {
  const DashKitHost({
    required this.onOpen,
    required this.branches,
    required super.child,
    super.key,
  });

  /// Opens a location in the app (a menu's link, a record page's Back).
  final void Function(BuildContext context, String location) onOpen;
  final DashBranchChoices branches;

  /// The branches the top bar offers, watched.
  static DashBranchChoices? branchesOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashKitHost>()?.branches;

  /// Opens [location] through the shell.
  static void open(BuildContext context, String location) => context
      .getInheritedWidgetOfExactType<DashKitHost>()
      ?.onOpen(context, location);

  @override
  bool updateShouldNotify(DashKitHost old) => !branches.sameAs(old.branches);
}
