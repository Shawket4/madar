import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../display.dart';
import '../foundation/l10n.dart';
import '../page.dart';
import 'acts.dart';
import 'host.dart';
import 'tabs.dart';

/// The list a record belongs to.
@immutable
class DashBack {
  const DashBack({required this.to, required this.label, this.onBack});

  /// Its location (warmed before the press).
  final String to;

  /// The list's name ("Branches"): Back is read as "Back to Branches", and a
  /// record that never loaded is titled by it.
  final String label;

  /// Goes there another way; else the shell opens [to].
  final VoidCallback? onBack;
}

/// One item, person, branch, supplier or order, at its own address: Back, the
/// name with its status, one line, the main button, the ⋮ menu, one row of
/// tabs. [loading] and [error] hide tabs, buttons and the content: they act
/// on the record, so they wait for it.
class DashRecordPage extends StatelessWidget {
  const DashRecordPage({
    required this.back,
    required this.title,
    required this.child,
    this.status,
    this.subtitle,
    this.subtitleWidget,
    this.primary,
    this.more = const [],
    this.moreBusy = false,
    this.tabs,
    this.loading = false,
    this.error,
    this.onRetry,
    this.retrying = false,
    this.width = DashPageWidth.full,
    this.scrollController,
    super.key,
  });

  final DashBack back;
  final String title;

  /// A [DashStatusPill] beside the title.
  final Widget? status;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Widget? primary;
  final List<DashAct> more;
  final bool moreBusy;
  final DashTabRow? tabs;
  final bool loading;

  /// The failed read (the query's error), or a sentence. Shown instead of the
  /// content, with Retry.
  final Object? error;
  final VoidCallback? onRetry;
  final bool retrying;
  final DashPageWidth width;
  final ScrollController? scrollController;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final failed = error != null;
    final waiting = loading && !failed;
    final ready = !failed && !loading;
    final e = error;
    return DashPageScaffold(
      title: title.isEmpty ? back.label : title,
      titleLoading: waiting,
      status: ready ? status : null,
      subtitle: ready ? subtitle : null,
      subtitleWidget: ready ? subtitleWidget : null,
      actions: [if (ready) ?primary],
      menu: ready && more.isNotEmpty
          ? DashPageMenu(acts: more, busy: moreBusy)
          : null,
      tabs: ready ? tabs?.strip() : null,
      onBack: back.onBack ?? () => DashKitHost.open(context, back.to),
      backTo: back.to,
      backLabel: context.dashStrings.backTo(back.label),
      width: width,
      scrollController: scrollController,
      body: failed
          ? DashErrorState(
              message: e is String
                  ? e
                  : DashKitLocalizations.errorTextOf(context, e!),
              onRetry: onRetry,
              retrying: retrying,
            )
          : waiting
          ? Semantics(
              label: context.dashStrings.loading,
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: Space.lg,
                children: [
                  DashSkeleton(height: 160, radius: Radii.card),
                  DashSkeleton(height: 256, radius: Radii.card),
                ],
              ),
            )
          : child,
    );
  }
}
