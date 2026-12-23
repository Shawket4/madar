/// New / edit account: code, English and Arabic names, and the subtype
/// (grouped by type; the type follows the subtype). An account that has
/// entries keeps its subtype (the server refuses `ACC_ACCOUNT_USED`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Account, CreateAccount, Subtype, UpdateAccount;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'accounts_data.dart';
import 'accounts_logic.dart';
import 'value_cell.dart';

/// The form of one opening, keyed by the account's id (or `new`).
final accountFormProvider = NotifierProvider.autoDispose
    .family<
      ValueCell<AccountForm>,
      AccountForm,
      ({String id, Account? account})
    >(
      (k) => ValueCell(() {
        final a = k.account;
        return a == null
            ? const AccountForm()
            : AccountForm(
                code: a.code,
                nameEn: a.nameEn,
                nameAr: a.nameAr,
                subtype: a.subtype.value,
              );
      }),
    );

/// Opens the dialog; true once the account was saved.
Future<bool?> showAccountDialog(BuildContext context, {Account? account}) =>
    DashDialog.show<bool>(
      context,
      builder: (_) => AccountDialog(account: account),
    );

class AccountDialog extends ConsumerWidget {
  const AccountDialog({this.account, super.key});

  final Account? account;

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    ValueCell<AccountForm> cell,
    AccountForm form,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).accounting;
    final bus = ref.read(realtimeBusProvider);
    final orgId = ref.read(orgIdProvider);
    final a = account;
    if (a == null && orgId == null) return;
    cell.update((s) => s.copyWith(busy: true));
    try {
      if (a == null) {
        await api.createAccount(
          orgId: orgId!,
          body: CreateAccount(
            code: form.code.trim(),
            nameEn: form.nameEn.trim(),
            nameAr: form.nameAr.trim(),
            subtype: Subtype.fromJson(form.subtype!),
          ),
        );
      } else {
        await api.updateAccount(
          id: a.id,
          body: UpdateAccount(
            code: form.code.trim() == a.code ? null : form.code.trim(),
            nameEn: form.nameEn.trim() == a.nameEn ? null : form.nameEn.trim(),
            nameAr: form.nameAr.trim() == a.nameAr ? null : form.nameAr.trim(),
            subtype: form.subtype == a.subtype.value
                ? null
                : Subtype.fromJson(form.subtype!),
          ),
        );
      }
      bus.invalidate(accountingPathFamilies);
      if (!context.mounted) return;
      DashToast.success(
        context,
        t(a == null ? 'accounting.toast.saved' : 'accounting.toast.saved'),
      );
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      cell.update((s) => s.copyWith(busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final key = (id: account?.id ?? 'new', account: account);
    final form = ref.watch(accountFormProvider(key));
    final cell = ref.read(accountFormProvider(key).notifier);
    final subtypeLocked = account?.used ?? false;
    return DashDialog(
      title: t(
        account == null
            ? 'accounting.accounts.newTitle'
            : 'accounting.accounts.editTitle',
      ),
      description: t('accounting.accounts.dialogDesc'),
      actions: DashDialogActions(
        busy: form.busy,
        onSave: form.valid ? () => _save(context, ref, cell, form) : null,
      ),
      children: [
        DashTextField(
          key: const ValueKey('acc-code'),
          label: t('accounting.common.code'),
          requiredMark: true,
          mono: true,
          textDirection: TextDirection.ltr,
          value: form.code,
          onChanged: (v) => cell.update((s) => s.copyWith(code: v)),
        ),
        DashTextField(
          key: const ValueKey('acc-name-en'),
          label: t('accounting.accounts.nameEn'),
          requiredMark: true,
          textDirection: TextDirection.ltr,
          value: form.nameEn,
          onChanged: (v) => cell.update((s) => s.copyWith(nameEn: v)),
        ),
        DashTextField(
          key: const ValueKey('acc-name-ar'),
          label: t('accounting.accounts.nameAr'),
          requiredMark: true,
          textDirection: TextDirection.rtl,
          value: form.nameAr,
          onChanged: (v) => cell.update((s) => s.copyWith(nameAr: v)),
        ),
        DashSelectField<String>(
          key: const ValueKey('acc-subtype'),
          label: t('accounting.accounts.subtype'),
          placeholder: t('accounting.accounts.pickSubtype'),
          requiredMark: true,
          enabled: !subtypeLocked,
          description: subtypeLocked
              ? t('accounting.accounts.kindLocked')
              : null,
          value: form.subtype,
          options: [
            for (final type in accountTypeOrder)
              for (final s in subtypesByType[type]!)
                DashOption<String>(
                  value: s,
                  label: t('accounting.subtypes.$s'),
                  group: t('accounting.accountTypes.$type'),
                ),
          ],
          onChanged: (v) => cell.update((s) => s.copyWith(subtype: v)),
        ),
        if (form.subtype != null && typeOfSubtype(form.subtype!) != null)
          Text(
            t(
              'accounting.accounts.typeFollows',
              args: {
                'type': t(
                  'accounting.accountTypes.${typeOfSubtype(form.subtype!)}',
                ),
              },
            ),
            style: DashType.small.copyWith(color: c.textMuted),
          ),
      ],
    );
  }
}
