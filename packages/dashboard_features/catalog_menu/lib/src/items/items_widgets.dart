/// The items page's small parts: the price-tax hint, an item's picture and
/// price, the switch for one branch, a category's tile and the price box.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        AssetGroupRef,
        AssetGroupRefReadyGroupRef,
        BranchMenuOverride,
        Category,
        DashboardApi,
        MenuItemWithCosts,
        PriceOverrideRequest,
        SkuCost;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/category_picture.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'items_data.dart';

/// The card image tile's side (`size-11`).
const double menuTileSize = 44;

/// A category drawing inside that tile (`size-7`).
const double menuTileArtSize = 28;

// ── price-tax hint ─────────────────────────────────────────────────────────

/// Whether a menu price already holds the tax (`PriceTaxHint`): nothing
/// when the org is not loaded or has no tax.
class PriceTaxHint extends ConsumerWidget {
  const PriceTaxHint({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final org = ref.watch(currentOrgProvider).value;
    if (org == null || !(org.taxRate > 0)) return const SizedBox.shrink();
    final rate = ltr(formatRate(org.taxRate));
    final main = org.taxInclusive
        ? t('menu.priceIncludesTax', args: {'rate': rate})
        : t('menu.priceExcludesTax', args: {'rate': rate});
    return Text(
      '$main · ${t('menu.priceTaxBranchNote')}',
      key: const ValueKey('price-tax-hint'),
      style: DashType.small.copyWith(color: context.madarColors.textSecondary),
    );
  }
}

// ── image tile ─────────────────────────────────────────────────────────────

/// The picture to show for a row: its ready asset's tile, else the legacy
/// URL.
String? menuImageUrl(AssetGroupRef? image, String? legacy) {
  if (image is AssetGroupRefReadyGroupRef) {
    final v = image.value.variants;
    final url = (v.tile ?? v.full ?? v.thumb)?.url;
    if (url != null && url.isNotEmpty) return url;
  }
  return legacy == null || legacy.isEmpty ? null : legacy;
}

/// The 44 px tile on a card (and 36 px in the reorder list): the picture,
/// else [icon].
class MenuImageTile extends StatelessWidget {
  const MenuImageTile({
    required this.url,
    required this.icon,
    this.size = menuTileSize,
    super.key,
  });

  final String? url;
  final String icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final glyph = Center(
      child: DashIcon(icon, size: IconSize.md, color: c.textSecondary),
    );
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: url == null
          ? glyph
          : Image.network(
              url!,
              fit: BoxFit.cover,
              cacheWidth: dashThumbDecodeWidth(context, size),
              errorBuilder: (_, _, _) => glyph,
            ),
    );
  }
}

/// A category's tile (44 px on its card, 36 px in the reorder list): the
/// picture the server resolved for it ([CategoryPicture]), else a tag. A
/// server from before resolved pictures answers none: then the category's
/// own picture, as before.
class CategoryImageTile extends StatelessWidget {
  const CategoryImageTile({
    required this.category,
    this.size = menuTileSize,
    this.artSize = menuTileArtSize,
    super.key,
  });

  final Category category;
  final double size;

  /// A drawing sits inside the tile, this much across.
  final double artSize;

  @override
  Widget build(BuildContext context) {
    final resolved = category.resolvedImage;
    if (resolved == null) {
      return MenuImageTile(
        url: menuImageUrl(category.image, category.imageUrl),
        icon: 'tag',
        size: size,
      );
    }
    final c = context.madarColors;
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.control),
      ),
      child: CategoryPicture(
        image: resolved,
        artSize: artSize,
        decodeExtent: size,
        fallback: DashIcon('tag', size: IconSize.md, color: c.textSecondary),
      ),
    );
  }
}

/// The picture of an item's card: the widest one its asset holds.
String? menuCardImageUrl(AssetGroupRef? image, String? legacy) {
  if (image is AssetGroupRefReadyGroupRef) {
    final v = image.value.variants;
    final url = (v.full ?? v.tile ?? v.thumb)?.url;
    if (url != null && url.isNotEmpty) return url;
  }
  return legacy == null || legacy.isEmpty ? null : legacy;
}

// ── the price on a card ────────────────────────────────────────────────────

/// The smallest price's size: its food cost is the one a card shows.
SkuCost? cheapestSku(List<SkuCost> skus) => skus.fold<SkuCost?>(
  null,
  (low, s) => low != null && low.price <= s.price ? low : s,
);

/// An item's one price, or "from" the smallest size's.
String itemPriceText(Translator t, DashFormat f, MenuItemWithCosts m) {
  final from = m.skuCosts.length > 1 ? cheapestSku(m.skuCosts) : null;
  if (from != null && m.skuCosts.any((s) => s.price != from.price)) {
    return t('menu.priceFrom', args: {'price': f.fmtMoney(from.price)});
  }
  return f.fmtMoney(from?.price ?? m.basePrice);
}

/// [itemPriceText], with every size's price in the hint.
class ItemPrice extends ConsumerWidget {
  const ItemPrice({required this.item, super.key});

  final MenuItemWithCosts item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    // One line on the narrowest card: a price never breaks before its currency.
    final text = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Text(
        dashFigure(itemPriceText(t, f, item)),
        maxLines: 1,
        style: DashType.bodyMedium.copyWith(
          color: item.isActive ? c.textPrimary : c.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
    if (item.skuCosts.length < 2) return text;
    return Tooltip(
      message: [
        for (final s in item.skuCosts)
          '${sizeLabelText(s.sizeLabel, t('recipes.oneSize'))} '
              '${f.fmtMoney(s.price)}',
      ].join(' · '),
      child: text,
    );
  }
}

// ── branch availability ────────────────────────────────────────────────────

/// The branch scope of an override row.
PriceOverrideRequest _branchRow(
  String branchId,
  String type,
  String target, {
  bool write = false,
  int? price,
  bool? available,
}) => PriceOverrideRequest(
  scope: 'branch',
  branchId: branchId,
  targetType: type,
  targetId: target,
  price: price,
  isAvailable: available,
  explicitNulls: write ? const {'price', 'is_available'} : const {},
);

mixin _ToggleRun<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;

  Future<void> run(Future<void> Function(DashboardApi api) writes) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final invalidate = ref.menuInvalidate;
    setState(() => busy = true);
    try {
      await writes(api);
      invalidate.catalog();
      if (mounted) DashToast.success(context, t('common.savedChanges'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

/// "On sale at this branch": the same rows as Pricing & availability's switch.
/// Availability is per size, so a change reads the item's studio and writes one
/// branch row per size. Off keeps any branch price; on clears it.
class ItemBranchSwitch extends ConsumerStatefulWidget {
  const ItemBranchSwitch({
    required this.branchId,
    required this.itemId,
    required this.itemName,
    required this.row,
    this.enabled = true,
    super.key,
  });

  final String branchId;
  final String itemId;
  final String itemName;
  final BranchMenuOverride? row;
  final bool enabled;

  @override
  ConsumerState<ItemBranchSwitch> createState() => _ItemBranchSwitchState();
}

class _ItemBranchSwitchState extends ConsumerState<ItemBranchSwitch>
    with _ToggleRun {
  Future<void> _change(bool on) => run((api) async {
    final studio = await api.menu.getStudio(id: widget.itemId);
    final rows = {
      for (final b in studio.availability.branches)
        if (b.branchId == widget.branchId)
          for (final s in b.sizes) s.sizeId: s,
    };
    for (final size in studio.sizes) {
      final row = rows[size.id];
      if (on && row?.price == null) {
        if (row != null) {
          await api.menu.deletePriceOverride(
            body: _branchRow(widget.branchId, 'menu_item_size', size.id),
          );
        }
      } else {
        await api.menu.putPriceOverride(
          body: _branchRow(
            widget.branchId,
            'menu_item_size',
            size.id,
            write: true,
            price: row?.price,
            available: on ? null : false,
          ),
        );
      }
    }
  });

  @override
  Widget build(BuildContext context) => DashSwitch(
    value: widget.row?.isAvailable ?? true,
    semanticLabel: context.t(
      'menu.atBranchNamed',
      args: {'name': widget.itemName},
    ),
    enabled: widget.enabled && !busy,
    onChanged: _change,
  );
}

// ── dialog fields ──────────────────────────────────────────────────────────

/// Keeps a money box to what `<input type=number step=0.01 min=0>` lets a
/// form submit: digits and one point, two decimals at most.
final List<TextInputFormatter> priceInputFormatters = [
  dashLatinDigits,
  FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
  TextInputFormatter.withFunction((old, next) {
    final v = next.text.replaceAll(',', '.');
    final ok = RegExp(r'^\d*(\.\d{0,2})?$').hasMatch(v);
    return ok ? next.copyWith(text: v) : old;
  }),
];

/// A price box in pounds: "Price (EGP)" (the currency in the active
/// language).
class MenuPriceField extends StatelessWidget {
  const MenuPriceField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.errorText,
    this.onSubmit,
    this.description,
    super.key,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final String? errorText;
  final VoidCallback? onSubmit;
  final String? description;

  @override
  Widget build(BuildContext context) => DashTextField(
    label: label,
    value: value,
    errorText: errorText,
    description: description,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: priceInputFormatters,
    textDirection: TextDirection.ltr,
    onChanged: onChanged,
    onSubmitted: onSubmit == null ? null : (_) => onSubmit!(),
  );
}
