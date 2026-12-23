/// `/settings/integrations` Integrations (`features/integrations/
/// integrations-page.tsx`, SET-INT rows): the partner credentials that read
/// one branch's order analytics.
///
/// A shop may AUDIT the list (`integrations.read`); issuing, rotating and
/// revoking are Madar's (platform admins), and the backend refuses them for
/// anyone else, so nobody else is shown a button that will only fail.
///
/// Rendered inside the settings shell (`routes.dart`), so its
/// [DashListPage] draws as a pane: a section heading, no page gutter.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show CredentialSummary, CredentialWithSecret;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_query.dart';
import 'credential_dialog.dart';
import 'handoff_content.dart' show HandoffMode;
import 'handoff_dialog.dart';
import 'integrations_data.dart';
import 'secure_random.dart';

class IntegrationsPage extends ConsumerStatefulWidget {
  const IntegrationsPage({this.edit, super.key});

  /// `?edit=new` (SET-SHL-012, SET-INT-014): the issue dialog, platform
  /// admins only.
  final String? edit;

  @override
  ConsumerState<IntegrationsPage> createState() => _IntegrationsPageState();
}

class _IntegrationsPageState extends ConsumerState<IntegrationsPage> {
  /// The issue dialog is up (opened from `?edit=new`).
  bool _dialogOpen = false;

  void _setEdit(String? value) => context.setPageQuery({'edit': value});

  String _q = '';

  /// Opens the issue dialog `?edit=new` asks for, once, for a platform admin
  /// only (anyone else typing it sees nothing, and the param stays, as on
  /// the web). Closing it removes the param; issuing opens the handoff.
  void _syncDialog({required bool platform}) {
    if (_dialogOpen || widget.edit != 'new' || !platform) return;
    _dialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final created = await showCredentialDialog(context);
      _dialogOpen = false;
      if (!mounted) return;
      if (context.pageQuery['edit'] != null) _setEdit(null);
      if (created != null) {
        await showHandoffDialog(context, (
          credential: created,
          mode: HandoffMode.created,
        ));
      }
    });
  }

  Future<void> _rotate(CredentialSummary c) async {
    final t = ref.read(tProvider);
    // Never mint a password that cannot be packaged into a handoff file.
    if (!IntegrationsRandom.available) {
      DashToast.error(context, t('integrations.handoff.noSecureRandom'));
      return;
    }
    final ok = await dashConfirm(
      context,
      title: t('integrations.rotateTitle', args: {'name': c.name}),
      text: t('integrations.rotateHint', args: {'name': c.name}),
      verb: t('integrations.rotate'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    final CredentialWithSecret next;
    try {
      next = await api.integrations.rotateCredential(id: c.id);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return;
    }
    invalidateCredentials(bus);
    if (mounted) {
      await showHandoffDialog(context, (
        credential: next,
        mode: HandoffMode.rotated,
      ));
    }
  }

  Future<void> _revoke(CredentialSummary c) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('integrations.revokeTitle', args: {'name': c.name}),
      text: t('integrations.revokeHint', args: {'name': c.name}),
      verb: t('integrations.revoke'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    try {
      await api.integrations.revokeCredential(id: c.id);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
      return;
    }
    invalidateCredentials(bus);
    if (mounted) DashToast.success(context, t('integrations.revoked'));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final title = t('integrations.title');
    final authz = ref.watch(authzProvider);
    // The grants decide what shows: nothing (or the access error) until
    // they are known, never a lock flashing first (SET-INT-031).
    if (!authz.ready) {
      return authz.error == null
          ? const SizedBox.shrink()
          : const AuthzLoadError();
    }
    if (!authz.can(Cap.integrationsRead)) {
      return Restricted(title: title);
    }
    if (ref.watch(orgIdProvider) == null) {
      return DashListPage(
        title: title,
        child: DashEmptyState(
          key: const ValueKey('integrations-pick-org'),
          icon: 'plug',
          title: t('users.pickOrg'),
        ),
      );
    }
    final platform = authz.platform;
    _syncDialog(platform: platform);
    final q = ref.watch(integrationCredentialsProvider);
    final rows = q.value ?? const <CredentialSummary>[];
    final needle = _q.trim().toLowerCase();
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashListPage(
        title: title,
        description: t(
          platform ? 'integrations.hint' : 'integrations.hintReadOnly',
        ),
        primary: platform
            ? DashButton(
                key: const ValueKey('integrations-issue'),
                label: t('integrations.issue'),
                icon: 'plus',
                // The dialog lists the org's branches.
                onIntent: () => ref.warm(branchesProvider),
                onPressed: () => _setEdit('new'),
              )
            : null,
        search: DashSearch(
          value: _q,
          onChange: (v) => setState(() => _q = v),
          placeholder: t('common.search'),
          debounce: null,
        ),
        child: _CredentialsTable(
          rows: [
            for (final c in rows)
              if ('${c.name} ${c.username} ${c.branchName}'
                  .toLowerCase()
                  .contains(needle))
                c,
          ],
          searching: needle.isNotEmpty,
          loading: q.awaitingFirst,
          errorText: q.failedFirst ? errorMessage(q.error, t) : null,
          retrying: q.isLoading,
          onRetry: () => ref.invalidate(integrationCredentialsProvider),
          onRotate: platform ? _rotate : null,
          onRevoke: platform ? _revoke : null,
        ),
      ),
    );
  }
}

class _CredentialsTable extends ConsumerWidget {
  const _CredentialsTable({
    required this.rows,
    required this.searching,
    required this.loading,
    required this.errorText,
    required this.retrying,
    required this.onRetry,
    required this.onRotate,
    required this.onRevoke,
  });

  final List<CredentialSummary> rows;

  /// Nothing matched is not "none yet".
  final bool searching;
  final bool loading;
  final String? errorText;
  final bool retrying;
  final VoidCallback onRetry;

  /// Null for a viewer who may only audit: no actions at all.
  final ValueChanged<CredentialSummary>? onRotate;
  final ValueChanged<CredentialSummary>? onRevoke;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final rotate = onRotate, revoke = onRevoke;
    return DashDataTable<CredentialSummary>(
      key: const ValueKey('integrations-table'),
      rows: rows,
      rowKey: (r) => r.id,
      loading: loading,
      errorMessage: errorText,
      retrying: retrying,
      onRetry: onRetry,
      rowSemanticLabel: (r) => r.name,
      empty: searching
          ? DashEmptyState(icon: 'search', title: t('common.noResults'))
          : DashEmptyState(
              icon: 'key-round',
              title: t('integrations.emptyTitle'),
              description: t('integrations.emptyHint'),
            ),
      rowActions: rotate == null || revoke == null
          ? null
          // A revoked credential is a permanent audit record: nothing left to
          // do to it.
          : (context, r) => isRevoked(r)
                ? const SizedBox.shrink()
                : DashRowMenu(
                    key: ValueKey('integrations-menu-${r.id}'),
                    name: r.name,
                    acts: [
                      DashAct(
                        label: t('integrations.rotate'),
                        icon: 'refresh-cw',
                        run: () => rotate(r),
                      ),
                      DashAct(
                        label: t('integrations.revoke'),
                        icon: 'trash-2',
                        danger: true,
                        run: () => revoke(r),
                      ),
                    ],
                  ),
      columns: [
        DashColumn<CredentialSummary>(
          id: 'name',
          label: t('integrations.label'),
          phone: DashPhoneRole.title,
          flex: 2,
          minWidth: 180,
          text: (r) => r.name,
          cell: (context, r) => _LabelCell(credential: r),
        ),
        DashColumn<CredentialSummary>(
          id: 'branch_name',
          label: t('integrations.branch'),
          text: (r) => r.branchName,
        ),
        DashColumn<CredentialSummary>(
          id: 'last_used_at',
          label: t('integrations.lastUsed'),
          minWidth: 190,
          text: (r) => r.lastUsedAt == null ? '' : isoString(r.lastUsedAt!),
          cell: (context, r) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: r.lastUsedAt == null
                ? Text(
                    t('integrations.never'),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  )
                : Text(
                    fmt.fmtDateTime(r.lastUsedAt),
                    style: DashType.mono.copyWith(color: c.textPrimary),
                  ),
          ),
        ),
        DashColumn<CredentialSummary>(
          id: 'status',
          label: t('common.status'),
          searchable: false,
          cell: (context, r) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: isRevoked(r)
                ? DashStatusPill(label: t('integrations.revokedStatus'))
                : DashStatusPill(
                    label: t('common.active'),
                    tone: DashTone.success,
                  ),
          ),
        ),
      ],
    );
  }
}

/// The label in bold and, under it, the username (left to right, mono).
class _LabelCell extends StatelessWidget {
  const _LabelCell({required this.credential});

  final CredentialSummary credential;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MadarClippedText(
          credential.name,
          textDirection: dashTextDirectionOf(credential.name),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DashType.bodyStrong.copyWith(color: c.textPrimary),
        ),
        MadarClippedText(
          credential.username,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: TextDirection.ltr,
          style: DashType.mono.copyWith(
            fontSize: DashType.small.fontSize,
            color: c.textSecondary,
          ),
        ),
      ],
    );
  }
}
