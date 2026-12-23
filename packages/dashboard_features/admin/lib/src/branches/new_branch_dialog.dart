/// New branch (the web's `new-branch-dialog.tsx`): the type, the name, the
/// address. Its page opens next, for everything else. No zone is sent: a new
/// branch follows the business's.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BranchKind, CreateBranchRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'branch_kind.dart';
import 'branches_data.dart';

/// Opens it; resolves with the new branch's id.
Future<String?> showNewBranchDialog(BuildContext context, BranchKind kind) =>
    DashDialog.show<String>(
      context,
      builder: (_) => NewBranchDialog(kind: kind),
    );

class NewBranchDialog extends ConsumerStatefulWidget {
  const NewBranchDialog({required this.kind, super.key});
  final BranchKind kind;

  @override
  ConsumerState<NewBranchDialog> createState() => _NewBranchDialogState();
}

class _NewBranchDialogState extends ConsumerState<NewBranchDialog> {
  final _form = GlobalKey<FormState>();
  late BranchKind _kind = widget.kind;
  String _name = '';
  String _address = '';
  bool _busy = false;

  Future<void> _create() async {
    final orgId = ref.read(orgIdProvider);
    if (_busy || orgId == null || !_form.currentState!.validate()) return;
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final address = _address.trim();
    setState(() => _busy = true);
    try {
      final made = await ref
          .read(apiProvider)
          .branches
          .createBranch(
            body: CreateBranchRequest(
              orgId: orgId,
              kind: _kind,
              name: _name.trim(),
              address: address.isEmpty ? null : address,
              explicitNulls: address.isEmpty ? const {'address'} : const {},
            ),
          );
      invalidateBranches(bus);
      if (!mounted) return;
      DashToast.success(
        context,
        t('branches.addedToast', args: {'name': made.name}),
      );
      Navigator.of(context).pop(made.id);
    } on Object catch (e) {
      if (!mounted) return;
      DashToast.error(context, branchErrorText(e, t));
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    return Form(
      key: _form,
      child: DashDialog(
        title: t('branches.newTitle'),
        description: t('branches.newHint'),
        actions: DashDialogActions(
          label: t('common.create'),
          busy: _busy,
          onSave: _create,
        ),
        children: [
          DashSelectField<BranchKind>(
            key: const ValueKey('new-branch-kind'),
            label: t('branches.kind'),
            value: _kind,
            options: branchKindOptions(t, ref.watch(orgModulesProvider)),
            description: branchKindHint(t, _kind),
            onChanged: (v) => setState(() => _kind = v),
          ),
          DashTextField(
            key: const ValueKey('new-branch-name'),
            label: t('common.name'),
            value: _name,
            autofocus: true,
            validator: (v) =>
                v.trim().isEmpty ? t('common.requiredField') : null,
            onChanged: (v) => setState(() => _name = v),
          ),
          DashTextField(
            key: const ValueKey('new-branch-address'),
            label: t('branches.addressOptional'),
            value: _address,
            onChanged: (v) => setState(() => _address = v),
          ),
        ],
      ),
    );
  }
}
