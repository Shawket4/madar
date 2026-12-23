import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../buttons.dart';
import '../display.dart';
import '../foundation/l10n.dart';
import '../foundation/popover.dart';
import '../foundation/tokens.dart';

/// A branch as the kit's parts name it.
@immutable
class DashBranch {
  const DashBranch({required this.id, required this.name});
  final String id;
  final String name;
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
}

/// "Branches that differ", under a business rule: only those with something of
/// their own are listed; a branch that isn't in [value] follows the business.
class DashBranchExceptions<T> extends StatelessWidget {
  const DashBranchExceptions({
    required this.branches,
    required this.value,
    required this.onChange,
    required this.initial,
    required this.render,
    this.enabled = true,
    super.key,
  });

  /// The branches this person can choose from.
  final List<DashBranch> branches;

  /// Branch id to what it has of its own.
  final Map<String, T> value;
  final ValueChanged<Map<String, T>> onChange;

  /// What a branch starts with when it is added.
  final T Function(DashBranch branch) initial;

  /// The branch's own fields.
  final Widget Function(T value, ValueChanged<T> onChange, DashBranch branch)
  render;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.dashStrings;
    final differ = [
      for (final b in branches)
        if (value.containsKey(b.id)) b,
    ];
    final follow = [
      for (final b in branches)
        if (!value.containsKey(b.id)) b,
    ];
    final add = !enabled || follow.isEmpty
        ? null
        : DashMenu(
            items: [
              for (final b in follow)
                DashMenuItem(
                  label: b.name,
                  onSelected: () => onChange({...value, b.id: initial(b)}),
                ),
            ],
            builder: (context, menu) => DashButton(
              label: t.addBranch,
              icon: 'plus',
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              onPressed: menu.toggle,
            ),
          );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: t.branchesThatDiffer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t.branchesThatDiffer,
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    if (differ.isEmpty)
                      Text(
                        t.noneDiffer,
                        style: DashType.body.copyWith(color: c.textSecondary),
                      ),
                  ],
                ),
              ),
              ?add,
            ],
          ),
          if (differ.isNotEmpty)
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.control),
                border: Border.all(color: c.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, b) in differ.indexed)
                    Container(
                      key: ValueKey(b.id),
                      padding: const EdgeInsets.all(Space.md),
                      decoration: i == 0
                          ? null
                          : BoxDecoration(
                              border: Border(
                                top: BorderSide(color: c.hairline),
                              ),
                            ),
                      child: _exception(context, b),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _exception(BuildContext context, DashBranch b) {
    final c = context.madarColors;
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    final name = MadarClippedText(
      b.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
    );
    final fields = render(
      value[b.id] as T,
      (next) => onChange({...value, b.id: next}),
      b,
    );
    return Row(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      spacing: Space.md,
      children: [
        Expanded(
          child: wide
              ? Row(
                  spacing: Space.sm,
                  children: [
                    SizedBox(width: 160, child: name),
                    Expanded(child: fields),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.sm,
                  children: [name, fields],
                ),
        ),
        if (enabled)
          DashIconButton(
            icon: 'x',
            semanticLabel: context.dashStrings.followBusiness(b.name),
            onPressed: () => onChange({...value}..remove(b.id)),
          ),
      ],
    );
  }
}

/// Shown where a page (or a part of it) is about one branch and the top bar
/// says "All branches": a button per branch the top bar offers, which sets the
/// top bar's branch. It never picks one by itself: a branch set quietly would
/// turn the owner's next business-wide change into that branch's own.
class DashPickBranch extends StatelessWidget {
  const DashPickBranch({
    required this.title,
    required this.choices,
    this.hint,
    this.compact = false,
    this.only,
    super.key,
  });

  /// What picking one shows, as a question: "Which branch's week?"
  final String title;

  final DashBranchChoices choices;

  /// One line more, only when the title doesn't say why.
  final String? hint;

  /// Inside a card or a sheet with its own frame: a line and the buttons.
  final bool compact;

  /// Fewer branches than the top bar offers.
  final bool Function(DashBranch branch)? only;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.dashStrings;
    if (choices.errorMessage != null) {
      return DashErrorState(
        title: t.pickBranchLoadError,
        message: choices.errorMessage,
        onRetry: choices.onRetry,
        retrying: choices.retrying,
        framed: !compact,
      );
    }
    final loading = choices.loading || (choices.single && only == null);
    final offered = [
      for (final b in choices.branches)
        if (only?.call(b) ?? true) b,
    ];
    final none = !loading && offered.isEmpty;
    final words = none ? t.pickBranchNone : hint;
    final buttons = loading
        ? const DashSkeleton(width: 192, height: DashMetrics.target)
        : none
        ? null
        : Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            alignment: compact ? WrapAlignment.start : WrapAlignment.center,
            children: [
              for (final b in offered)
                DashButton(
                  label: b.name,
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => choices.onPick?.call(b.id),
                ),
            ],
          );
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs,
            children: [
              Text(
                title,
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              if (words != null)
                Text(
                  words,
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
            ],
          ),
          ?buttons,
        ],
      );
    }
    return DashEmptyState(
      icon: 'store',
      title: title,
      description: none ? words : [?hint, t.pickBranchSets].join(' '),
      action: buttons,
    );
  }
}
