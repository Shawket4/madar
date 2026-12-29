/// `/settings/brand` Brand (`features/settings/brand-pane.tsx`,
/// SET-BRD-001..021): the org's logo and card image (own-org uploads), its
/// web addresses, where else to find it (`social_links`), and the loyalty
/// card as customers will see it.
///
/// Rendered inside the settings shell (`routes.dart`), so its
/// [DashPageScaffold] draws as a pane. No client gate (the server decides);
/// module `pos` at the route. The read failing is not an error state on the
/// web: the pane renders with no org data (SET-BRD-003).
library;

import 'dart:typed_data';

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiFilePart,
        Org,
        UpdateOrgRequest,
        UploadCardImageMultipart,
        UploadLogoMultipart;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../qr/qr_providers.dart' show qrCodeProvider, qrTableSheetProvider;
import '../rewards/tap_data.dart' show tapStandQrProvider;
import 'brand_data.dart';
import 'brand_image.dart';
import 'card_face.dart';

/// Warms the pane's read when its rail row or palette entry is pointed at
/// (intent beyond the web: `route-prefetch.ts` has no case for this path).
void prefetchBrand(DashPrefetcher warm, Scope s) {
  if (s.orgId != null && warm.read(authzProvider).can(Cap.orgSettingsRead)) {
    warm(orgBrandProvider(s.orgId!));
  }
}

/// The loading cards (`h-40`).
abstract final class BrandMetrics {
  static const double cardBar = 160;

  /// The card's picture (`max-w-sm`).
  static const double cardWidth = 384;
}

class BrandPage extends ConsumerWidget {
  const BrandPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final orgId = ref.watch(orgIdProvider);
    final title = t('settings.brand');
    if (authz.ready && !authz.can(Cap.orgSettingsRead)) {
      return Restricted(title: title, who: t('servePick.noAccess'));
    }
    final q = orgId == null ? null : ref.watch(orgBrandProvider(orgId));
    final org = q?.value;
    return DashPageScope(
      branch: false,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('settings.brandDesc'),
        child: q == null
            ? DashEmptyState(icon: 'image', title: t('branches.pickOrg'))
            : org != null
            ? _content(context, ref, t, org)
            : q.failedFirst
            ? DashErrorState(
                key: const ValueKey('brand-failed'),
                title: t('servePick.loadError'),
                message: errorMessage(q.error, t),
                retryLabel: t('common.retry'),
                retrying: q.isLoading,
                onRetry: () => ref.invalidate(orgBrandProvider(orgId!)),
              )
            : const _BrandSkeleton(),
      ),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, Translator t, Org org) {
    final c = context.madarColors;
    // Uploading and removing are `org.settings.edit`; a reader sees the shop
    // as it is.
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.orgSettingsEdit)),
    );
    Widget uploader({
      required String key,
      required String? value,
      required String field,
      required String removeTitle,
    }) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: DashImageUploader(
        key: ValueKey(key),
        value: value,
        enabled: canEdit,
        onPick: () => _pick(ref),
        onUpload: (f) => _upload(context, ref, org.id, field, f),
        onRemove: value == null || value.isEmpty || !canEdit
            ? null
            : () => _remove(context, ref, org.id, field, t(removeTitle)),
        imageBuilder: (context, url) => brandImage(url),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        if (!org.customBranding) _TierNotice(t: t, c: c),
        DashFormSection(
          title: t('settings.logo'),
          hint: t('settings.logoHint'),
          children: [
            uploader(
              key: 'brand-logo',
              value: org.logoUrl,
              field: 'logo',
              removeTitle: 'settings.removeLogo',
            ),
          ],
        ),
        DashFormSection(
          title: t('settings.cardImage'),
          hint: t('settings.cardImageHint'),
          children: [
            uploader(
              key: 'brand-card-image',
              value: org.brandCardImage,
              field: 'image',
              removeTitle: 'settings.removeCardImage',
            ),
          ],
        ),
        DashFormSection(
          title: t('settings.cardPreview'),
          hint: t('settings.brandDerived'),
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: BrandMetrics.cardWidth,
                ),
                child: BrandCardFace(
                  brand: resolveCardBrand(org, programName: t('nav.loyalty')),
                  balance: 3,
                  target: 5,
                  toGo: 2,
                  memberName: t('settings.previewMember'),
                ),
              ),
            ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            key: const ValueKey('brand-links-moved'),
            label: t('settings.linksMoved'),
            variant: DashButtonVariant.link,
            size: DashButtonSize.compact,
            to: '/settings/links-qr',
            onPressed: () => context.go('/settings/links-qr'),
          ),
        ),
      ],
    );
  }

  /// After any change to the business's brand (the web's `refreshOrgBrand`).
  static void _refresh(ProviderContainer container, String orgId) => container
    ..invalidate(orgBrandProvider(orgId))
    // The logo the frame and every exported file wear.
    ..invalidate(publicBrandProvider)
    // Codes are kept for good, and the server draws the logo into them.
    ..invalidate(qrCodeProvider)
    ..invalidate(qrTableSheetProvider)
    ..invalidate(tapStandQrProvider);

  /// `PATCH /orgs/{id}` with the picture's field as null, after asking.
  static Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    String orgId,
    String field,
    String title,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).orgs;
    final container = ProviderScope.containerOf(context, listen: false);
    final ok = await dashConfirm(
      context,
      title: title,
      text: t('settings.removeImageBody'),
      verb: t('common.remove'),
      danger: true,
    );
    if (!ok) return;
    try {
      await api.updateOrg(
        id: orgId,
        body: UpdateOrgRequest(
          explicitNulls: {field == 'logo' ? 'logo_url' : 'brand_card_image'},
        ),
      );
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
      rethrow;
    }
    _refresh(container, orgId);
  }

  static Future<DashPickedFile?> _pick(WidgetRef ref) async {
    final f = await ref.read(fileGatewayProvider).pickImage();
    if (f == null) return null;
    return DashPickedFile(
      bytes: Uint8List.fromList(f.bytes),
      name: f.name,
      mimeType: f.mimeType ?? _mimeOf(f.name),
    );
  }

  static String _mimeOf(String name) =>
      switch (name.split('.').last.toLowerCase()) {
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        'gif' => 'image/gif',
        'svg' => 'image/svg+xml',
        _ => 'application/octet-stream',
      };

  /// `PUT /orgs/{id}/logo` (field `logo`) or `/card-image` (field `image`):
  /// toast, re-read the org (the palette is derived server-side), and hand
  /// the uploader the new address. A failure toasts the server's words and
  /// rethrows so the uploader shows them under the box too.
  static Future<String?> _upload(
    BuildContext context,
    WidgetRef ref,
    String orgId,
    String field,
    DashPickedFile f,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).orgs;
    final container = ProviderScope.containerOf(context, listen: false);
    final part = ApiFilePart(
      field: field,
      filename: f.name,
      bytes: f.bytes,
      contentType: f.mimeType,
    );
    final Org updated;
    try {
      updated = field == 'logo'
          ? await api.uploadOrgLogo(
              id: orgId,
              body: UploadLogoMultipart(logo: part),
            )
          : await api.uploadOrgCardImage(
              id: orgId,
              body: UploadCardImageMultipart(image: part),
            );
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
      rethrow;
    }
    _refresh(container, orgId);
    if (context.mounted) {
      DashToast.success(
        context,
        t(field == 'logo' ? 'settings.logoSaved' : 'settings.cardImageSaved'),
      );
    }
    final url = field == 'logo' ? updated.logoUrl : updated.brandCardImage;
    return url == null || url.isEmpty ? null : url;
  }
}

/// "Custom branding is not enabled", next to the preview it explains.
class _TierNotice extends StatelessWidget {
  const _TierNotice({required this.t, required this.c});

  final Translator t;
  final MadarColors c;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('brand-tier-off'),
    padding: const EdgeInsets.all(Space.md),
    decoration: BoxDecoration(
      color: c.muted.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(Radii.md),
      border: Border.all(color: c.hairline),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm + DashMetrics.hair,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: DashMetrics.hair),
          child: DashIcon('lock', size: IconSize.sm, color: c.textMuted),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs,
            children: [
              Text(
                t('settings.brandTierOff'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Text(
                t('settings.brandTierOffHint'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _BrandSkeleton extends ConsumerWidget {
  const _BrandSkeleton();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    key: const ValueKey('brand-loading'),
    label: ref.watch(tProvider)('common.loading'),
    child: const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSkeleton(height: BrandMetrics.cardBar, radius: Radii.card),
        DashSkeleton(height: BrandMetrics.cardBar, radius: Radii.card),
      ],
    ),
  );
}
