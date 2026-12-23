/// The user editor (ADM-USR-020..032, 053, 054; web `features/users/user-dialog.tsx`):
/// a dialog on a wide screen, a full-screen sheet on a phone.
///
/// A PIN and an email + password are INDEPENDENT credentials: both are
/// offered to every role, the role only decides which one is required, and
/// both reach the API when filled in. On edit a blank credential means
/// "keep the current one".
///
/// Editing your own account: the Role is shown but locked and Active Account
/// is not offered (the server refuses both), and neither is sent. A new
/// password ends the person's dashboard sessions (yours too, except the one
/// you are on); their till sessions only when "Also sign … out of the till"
/// is ticked.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        CreateUserRequest,
        Org,
        UpdateUserRequest,
        UserPublic,
        UserRole;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../branches/branches_data.dart' show adminBranchesProvider;
import '../orgs/orgs_providers.dart' show orgsListProvider;
import '../shared/org_errors.dart' show orgErrorWords;
import 'users_data.dart';
import 'users_page.dart' show roleLabel;
import 'works_at.dart';

/// Opens the user dialog: [user] null = "New User" (create), else "Edit
/// User". Resolves true when a user was created or saved, false when the
/// dialog closed without one.
Future<bool> showUserDialog(BuildContext context, {UserPublic? user}) async {
  final saved = await showDashDialog<bool>(
    context,
    builder: (_) => UserDialog(user: user),
  );
  return saved ?? false;
}

/// The radio's value for "no rule of its own" (follow the branch).
const String _tillFollow = 'follow';

/// What the till shows after the person closes it (Release D, S13): the two
/// wire values; anything else (a server that predates it) is "not set".
String? _tillRule(Object? v) => v == 'show' || v == 'hide' ? v as String : null;

/// Who can close a till, so whose "till report after close" applies: a
/// manager or owner force-closing a till uses their own setting. Not
/// kitchen (no till) and not super admin.
bool _closesTills(UserRole r) =>
    r == UserRole.teller ||
    r == UserRole.waiter ||
    r == UserRole.branchManager ||
    r == UserRole.orgAdmin;

/// The PATCH body with `till_close_report` beside the generated fields:
/// sent only when the person changed it ([send]); then a value is their own
/// rule and null follows the branch. Written here (not through
/// [UpdateUserRequest.tillCloseReport]) so an unchanged rule is never sent
/// and a null is an explicit one.
class _UserPatch extends UpdateUserRequest {
  _UserPatch(
    UpdateUserRequest base, {
    required this.tillRule,
    required this.send,
  }) : super(
         name: base.name,
         email: base.email,
         phone: base.phone,
         role: base.role,
         isActive: base.isActive,
         pin: base.pin,
         password: base.password,
         endTillSessions: base.endTillSessions,
         explicitNulls: base.explicitNulls,
       );

  final String? tillRule;
  final bool send;

  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(),
    if (send) 'till_close_report': tillRule,
  };
}

/// zod's `.email()`, near enough: something @ something . something.
final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

class UserDialog extends ConsumerStatefulWidget {
  const UserDialog({this.user, super.key});

  /// The person being edited; null creates one.
  final UserPublic? user;

  @override
  ConsumerState<UserDialog> createState() => _UserDialogState();
}

class _UserDialogState extends ConsumerState<UserDialog> {
  final _form = GlobalKey<FormState>();

  /// One `client_ref` per new account across tries (sweep T4): a save whose
  /// answer never came is that account, never a second one. The act names
  /// the credentials too (in memory only; the server keeps no hash of them).
  final _keys = AttemptKeys();
  bool _busy = false;
  bool _suggesting = false;

  late String _name;
  late String _email;
  late String _phone;
  late UserRole _role;
  late String? _orgId;
  String _pin = '';
  String _password = '';
  late bool _active;

  /// The person's own "till report after close" (null follows the branch),
  /// as read, and as on screen.
  String? _tillSaved;
  String? _tillOwn;

  /// Where a NEW person works: every branch, or the ones ticked. Null = as the
  /// form starts them ([startingPlaces]), until someone ticks a box.
  bool _worksAtAll = true;
  List<String>? _worksAt;

  /// With a new password while editing: end their till (PIN) sessions too.
  bool _endTill = false;

  UserPublic? get _user => widget.user;
  bool get _editing => _user != null;

  /// Editing your own account.
  bool get _self {
    final u = _user;
    return u != null && u.id == ref.read(currentSessionProvider)?.user.id;
  }

  @override
  void initState() {
    super.initState();
    // The web's `form.reset(...)` on open: PIN and password always blank.
    final u = _user;
    _name = u?.name ?? '';
    _email = u?.email ?? '';
    _phone = u?.phone ?? '';
    _role = u?.role ?? UserRole.teller;
    _orgId = u?.orgId ?? ref.read(orgIdProvider);
    _active = u?.isActive ?? true;
    _tillSaved = _tillRule(u?.toJson()['till_close_report']);
    _tillOwn = _tillSaved;
  }

  bool get _platform => ref.read(currentSessionProvider)?.isPlatform ?? false;

  bool get _till => isTillRole(_role);

  /// A Production person signs in with email and password and has no PIN.
  bool get _production => isProductionRole(_role);

  // ── validation (the web's zod schema) ──────────────────────────────────

  // Trimmed before the check: a name of only spaces is no name (the server
  // refuses it too, NAME_REQUIRED).
  String? _nameError(String v) =>
      v.trim().isEmpty ? ref.read(tProvider)('common.requiredField') : null;

  String? _pinError(String v) {
    final t = ref.read(tProvider);
    if (v.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(v)) {
      return t('users.pinError6');
    }
    if (_till && !_editing && v.isEmpty) return t('users.pinRequired');
    return null;
  }

  String? _emailError(String v) {
    final t = ref.read(tProvider);
    if (v.isNotEmpty && !_emailPattern.hasMatch(v)) {
      return t('common.invalidEmail');
    }
    if (_till ? (_password.isNotEmpty && v.isEmpty) : v.isEmpty) {
      return t('users.emailRequired');
    }
    return null;
  }

  String? _passwordError(String v) {
    final t = ref.read(tProvider);
    // Characters, as the server counts them (not UTF-16 units).
    if (v.isNotEmpty && v.runes.length < passwordMinLength) {
      return t('users.passwordMin8');
    }
    return !_till && !_editing && v.isEmpty
        ? t('users.passwordRequired')
        : null;
  }

  // ── actions ────────────────────────────────────────────────────────────

  /// The server picks a PIN nobody in the org is using; it is shown once,
  /// in the clear, because the admin has to read it out.
  Future<void> _generate() async {
    final t = ref.read(tProvider);
    setState(() => _suggesting = true);
    try {
      final s = await ref.read(apiProvider).users.suggestPin();
      if (mounted) setState(() => _pin = s.pin);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  /// What the form asks about where they work: someone who adds people only at
  /// their own branches names them.
  ({bool ask, bool everywhere}) _worksAtRule(Authz authz) => worksAtRule(
    _role,
    creatorEverywhere: authz.canEverywhere(Cap.staffUsersCreate),
  );

  /// The active places of the org the new person joins.
  static List<Branch> _activePlaces(List<Branch> all) => [
    for (final b in all)
      if (b.isActive) b,
  ];

  /// The branches sent with a new account; null = every branch (or a role that
  /// has them all).
  List<String>? _branchIds(String orgId) {
    final where = _worksAtRule(ref.read(authzProvider));
    if (!where.ask || (where.everywhere && _worksAtAll)) return null;
    return _worksAt ??
        startingPlaces(
          _role,
          _activePlaces(
            ref.read(adminBranchesProvider(orgId)).value ?? const [],
          ),
        );
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).users;
    // Kept before the call: a Cancel while it runs closes the dialog, and the
    // list must still refresh when the call lands (the web's global
    // `invalidateUsers()`).
    final bus = ref.read(realtimeBusProvider);
    final email = _email.isEmpty ? null : _email;
    final phone = _phone.isEmpty ? null : _phone;
    final pin = _pin.isEmpty || _production ? null : _pin;
    final password = _password.isEmpty ? null : _password;
    final self = _self;
    // A new password ends their dashboard sessions; their till sessions only
    // when the box is ticked.
    final endTill = password != null && _endTill;
    final name = _name;
    setState(() => _busy = true);
    try {
      final u = _user;
      if (u != null) {
        await api.updateUser(
          id: u.id,
          body: _UserPatch(
            UpdateUserRequest(
              name: _name,
              email: email,
              phone: phone,
              // Your own role and Active are not yours to change.
              role: self ? null : _role,
              isActive: self ? null : _active,
              pin: pin,
              password: password,
              endTillSessions: endTill ? true : null,
              explicitNulls: const {'email', 'phone'},
            ),
            tillRule: _tillOwn,
            // Only a rule the person changed: absent keeps the stored one.
            send: _closesTills(_role) && _tillOwn != _tillSaved,
          ),
        );
      } else {
        final current = ref.read(orgIdProvider);
        final orgId = (_platform ? _orgId : current) ?? current;
        if (orgId == null) return;
        final branchIds = _branchIds(orgId);
        final act = {
          'org': orgId,
          'name': _name,
          'role': '$_role',
          'email': email,
          'phone': phone,
          'pin': pin,
          'password': password,
          'branches': branchIds,
        };
        await api.createUser(
          body: CreateUserRequest(
            name: _name,
            role: _role,
            orgId: orgId,
            email: email,
            phone: phone,
            pin: pin,
            password: password,
            branchIds: branchIds,
            clientRef: _keys.keyFor(act),
            explicitNulls: const {'email', 'phone'},
          ),
        );
        _keys.settle(act);
      }
      bus.invalidate(const ['/users']);
      if (!mounted) return;
      DashToast.success(
        context,
        savedWords(
          t,
          editing: _editing,
          passwordChanged: password != null,
          self: self,
          endTill: endTill,
          name: name,
        ),
      );
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, orgErrorWords(e, t));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── the form ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final session = ref.watch(currentSessionProvider);
    final platform = session?.isPlatform ?? false;
    final pickOrg = platform && !_editing;
    final orgs = pickOrg
        ? ref.watch(orgsListProvider).value ?? const <Org>[]
        : const <Org>[];
    final self = _self;
    // Production is offered with the factory module: the picked org's for a
    // platform admin creating, else the signed-in org's.
    final factory = pickOrg
        ? orgs.any(
            (o) => o.id == _orgId && o.modules.contains(OrgModule.factory),
          )
        : ref.watch(orgModulesProvider.select((m) => m.has(OrgModule.factory)));
    final roles = roleChoices(
      roleOptionsFor(
        platform ? 'super_admin' : session?.user.role,
        factory: factory,
      ),
      _user?.role,
    );
    final wide =
        DashSurfaceScope.maybeOf(context) != DashSurfaceMode.fullScreen &&
        MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;

    Widget pair(Widget a, Widget b) => wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(child: a),
              Expanded(child: b),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.lg,
            children: [a, b],
          );

    final name = DashTextField(
      key: const ValueKey('user-name'),
      label: t('users.fullName'),
      value: _name,
      onChanged: (v) => setState(() => _name = v),
      validator: _nameError,
      onSubmitted: (_) => _submit(),
    );
    final role = DashSelectField<UserRole>(
      key: const ValueKey('user-role'),
      label: t('users.role'),
      // The person's own role is always among the options, so the field shows
      // what they are even when the viewer may not give it (ADM-USR-053).
      value: roles.contains(_role) ? _role : null,
      options: [
        for (final r in roles) DashOption(value: r, label: roleLabel(r, t)),
      ],
      // Your own role is not yours to change.
      enabled: !self,
      onChanged: (v) => setState(() {
        _role = v;
        _worksAt = null;
      }),
    );
    final phone = DashTextField(
      key: const ValueKey('user-phone'),
      label: t('users.phone'),
      value: _phone,
      keyboardType: TextInputType.phone,
      // A number reads left to right in Arabic too (see the divergence log).
      textDirection: TextDirection.ltr,
      onChanged: (v) => setState(() => _phone = v),
      onSubmitted: (_) => _submit(),
    );
    final org = DashSelectField<String>(
      key: const ValueKey('user-org'),
      label: t('users.org'),
      value: _orgId,
      options: [for (final o in orgs) DashOption(value: o.id, label: o.name)],
      onChanged: (v) => setState(() {
        _orgId = v;
        _worksAt = null;
      }),
    );
    final where = _worksAtRule(ref.watch(authzProvider));
    final placesOrg =
        (platform ? _orgId : null) ?? ref.watch(orgIdProvider) ?? '';
    final Widget? worksAt;
    if (_editing || !where.ask || placesOrg.isEmpty) {
      worksAt = null;
    } else {
      final places = ref
          .watch(adminBranchesProvider(placesOrg))
          .whenData(_activePlaces);
      worksAt = WorksAtField(
        key: const ValueKey('user-works-at'),
        places: places,
        onRetry: () => ref
          ..invalidate(branchesProvider)
          ..invalidate(adminBranchesProvider(placesOrg)),
        everywhere: where.everywhere,
        all: _worksAtAll,
        onAll: (v) => setState(() => _worksAtAll = v),
        value: _worksAt ?? startingPlaces(_role, places.value ?? const []),
        onChanged: (ids) => setState(() => _worksAt = ids),
      );
    }
    final pinLabel = t(_till ? 'users.pin6' : 'users.pinOptional');
    final pin = DashFormField<String>(
      key: const ValueKey('user-pin'),
      label: pinLabel,
      value: _pin,
      validator: _pinError,
      builder: (context, invalid) => Row(
        spacing: Space.sm,
        children: [
          Expanded(
            child: DashTextInput(
              value: _pin,
              semanticLabel: pinLabel,
              invalid: invalid,
              placeholder: _editing ? '••••••' : null,
              keyboardType: TextInputType.number,
              maxLength: 6,
              mono: true,
              textDirection: TextDirection.ltr,
              inputFormatters: [
                dashLatinDigits,
                FilteringTextInputFormatter.digitsOnly,
              ],
              onChanged: (v) => setState(() => _pin = v),
              onSubmitted: (_) => _submit(),
            ),
          ),
          DashButton(
            key: const ValueKey('user-generate-pin'),
            label: t('users.generatePin'),
            variant: DashButtonVariant.outline,
            loading: _suggesting,
            onPressed: _generate,
          ),
        ],
      ),
    );
    final email = DashTextField(
      key: const ValueKey('user-email'),
      label: t(_till ? 'users.emailOptional' : 'auth.email'),
      value: _email,
      keyboardType: TextInputType.emailAddress,
      textDirection: TextDirection.ltr,
      onChanged: (v) => setState(() => _email = v),
      validator: _emailError,
      onSubmitted: (_) => _submit(),
    );
    final password = DashTextField(
      key: const ValueKey('user-password'),
      label: t(_till ? 'users.passwordOptional' : 'auth.password'),
      value: _password,
      obscure: true,
      placeholder: _editing ? t('users.leaveBlank') : null,
      onChanged: (v) => setState(() => _password = v),
      validator: _passwordError,
      onSubmitted: (_) => _submit(),
    );
    final hint = Text(
      t(_till ? 'users.posCredHint2' : 'users.dashCredHint2'),
      style: DashType.small.copyWith(color: c.textSecondary),
    );
    // A new password on edit: ask whether their till sessions end too.
    final endTill = _editing && _password.isNotEmpty
        ? Container(
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              color: c.muted,
              borderRadius: BorderRadius.circular(Radii.control),
            ),
            child: DashCheckboxField(
              key: const ValueKey('user-end-till'),
              label: self
                  ? t('users.endTillSelf')
                  : t('users.endTillOther', args: {'name': _user?.name}),
              description: t('users.endTillHint'),
              value: _endTill,
              onChanged: (v) => setState(() => _endTill = v),
            ),
          )
        : null;
    // What the till shows after this person closes it: their own rule, or the
    // branch's. Only for someone who works a till, on an existing account.
    final tillReport = _editing && _closesTills(_role)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              DashRadioGroup<String>(
                key: const ValueKey('user-till-close'),
                label: t('tillClose.title'),
                value: _tillOwn ?? _tillFollow,
                options: [
                  DashOption(
                    value: _tillFollow,
                    label: t('tillClose.followBranchPlain'),
                  ),
                  DashOption(value: 'show', label: t('tillClose.show')),
                  DashOption(value: 'hide', label: t('tillClose.hide')),
                ],
                onChanged: (v) =>
                    setState(() => _tillOwn = v == _tillFollow ? null : v),
              ),
              Text(
                _tillOwn == null
                    ? t('tillClose.hintFollowsBranches')
                    : t(
                        'tillClose.hintOwn',
                        args: {
                          'sentence': t(
                            _tillOwn == 'hide'
                                ? 'tillClose.sentenceHide'
                                : 'tillClose.sentenceShow',
                          ),
                        },
                      ),
                key: const ValueKey('user-till-close-hint'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
              Text(
                t('tillClose.versionNote'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
            ],
          )
        : null;
    // Switching yourself off is not offered (the server refuses it).
    final active = _editing && !self
        ? Container(
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              color: c.muted,
              borderRadius: BorderRadius.circular(Radii.control),
            ),
            child: DashSwitchField(
              key: const ValueKey('user-active'),
              label: t('users.activeAccount'),
              description: t('users.activeHint'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
          )
        : null;

    return DashSurface(
      title: t(_editing ? 'users.editTitle' : 'users.newTitle'),
      description: t('users.subtitle'),
      body: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            name,
            // Role first: it decides which credential the rest asks for.
            if (pickOrg) ...[pair(role, org), phone] else pair(role, phone),
            ?worksAt,
            if (!_production) pin,
            pair(email, password),
            ?endTill,
            hint,
            ?tillReport,
            ?active,
          ],
        ),
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          // The web keeps Cancel enabled while saving (ADM-USR-053).
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('user-submit'),
          label: t(_editing ? 'common.saveChanges' : 'common.create'),
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// The toast after a save: "User created" / "User updated", or, when the
/// save set a new password, who was signed out of what.
String savedWords(
  Translator t, {
  required bool editing,
  required bool passwordChanged,
  required bool self,
  required bool endTill,
  required String name,
}) {
  if (!editing) return t('users.createdToast');
  if (!passwordChanged) return t('users.updatedToast');
  if (self) {
    return t(
      endTill ? 'users.passwordChangedSelfTill' : 'users.passwordChangedSelf',
    );
  }
  return t(
    endTill ? 'users.passwordChangedOtherTill' : 'users.passwordChangedOther',
    args: {'name': name},
  );
}
