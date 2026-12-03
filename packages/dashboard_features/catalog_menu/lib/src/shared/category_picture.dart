/// The picture a category resolves to, drawn (the web's
/// `features/menu/category-picture.tsx`).
///
/// The server decides which picture a category shows and says why
/// (`Category.resolvedImage`): a drawing of the built-in library (the shop's
/// pick, or the automatic match), or a photograph (the shop's own upload, or
/// one of the category's items). This file only draws the answer: a drawing
/// in the page's ink, a photograph cropped to the tile, and the caller's
/// fallback when there is no picture, the picture cannot be read, or the
/// source is one this build does not know.
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart' show CategoryImage;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show dashThumbDecodeWidth;
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How a resolved picture is drawn.
enum CategoryPictureKind {
  /// A drawing of the built-in library, tinted with the page's ink.
  art,

  /// A photograph: the shop's own, or one of the category's items.
  photo,

  /// No picture (or a source this build does not know).
  none,
}

/// How [image] is drawn (`categoryPictureKind`).
CategoryPictureKind categoryPictureKind(CategoryImage? image) {
  final url = image?.url;
  if (image == null || url == null || url.isEmpty) {
    return CategoryPictureKind.none;
  }
  return switch (image.source) {
    'override_catalog' || 'matched' when (image.catalogKey ?? '').isNotEmpty =>
      CategoryPictureKind.art,
    'override_upload' || 'item' => CategoryPictureKind.photo,
    _ => CategoryPictureKind.none,
  };
}

/// One drawing of the library: its key, and the address the server lists it
/// at. The address carries the drawing's version, so a redrawn kind is read
/// again and an unchanged one never is.
typedef CategoryArtRef = ({String key, String url});

/// `GET /category-images/{key}.svg`: a drawing's SVG text, through the app's
/// own transport. Kept once read (a drawing never changes at its address); a
/// failed read is dropped with the widget, so the next one that shows it
/// tries again.
final categoryArtProvider = FutureProvider.autoDispose
    .family<String, CategoryArtRef>((ref, art) async {
      final bytes = await ref
          .watch(apiProvider)
          .menu
          .getCategoryImageArt(file: '${art.key}.svg');
      ref.keepAlive();
      return utf8.decode(bytes);
    });

/// A drawing of the library in one [color], [size] across: empty while it
/// is being read (no flash of something else), [fallback] when it cannot be.
class CategoryArt extends ConsumerWidget {
  const CategoryArt({
    required this.art,
    required this.size,
    required this.color,
    this.fallback,
    super.key,
  });

  final CategoryArtRef art;
  final double size;
  final Color color;
  final Widget? fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(categoryArtProvider(art));
    final svg = read.value;
    if (svg == null) {
      return SizedBox.square(
        dimension: size,
        child: read.hasError ? fallback : null,
      );
    }
    return MadarCategoryArt(
      svg: svg,
      color: color,
      size: size,
      fallback: fallback,
    );
  }
}

/// The picture [image] says, filling its parent: a drawing [artSize] across
/// in the middle, or a photograph cropped to fit; else [fallback].
class CategoryPicture extends StatelessWidget {
  const CategoryPicture({
    required this.image,
    required this.artSize,
    required this.fallback,
    this.decodeExtent,
    super.key,
  });

  /// The photograph, for tests.
  static const Key photoKey = ValueKey('category-picture-photo');

  final CategoryImage? image;
  final double artSize;
  final Widget fallback;

  /// The tile's side in logical px: a photograph is decoded for it, never at
  /// the upload's full size.
  final double? decodeExtent;

  @override
  Widget build(BuildContext context) {
    final image = this.image;
    switch (categoryPictureKind(image)) {
      case CategoryPictureKind.art:
        return Center(
          child: CategoryArt(
            art: (key: image!.catalogKey!, url: image.url!),
            size: artSize,
            color: context.madarColors.textPrimary,
            fallback: Center(child: fallback),
          ),
        );
      case CategoryPictureKind.photo:
        final extent = decodeExtent;
        return Image.network(
          image!.url!,
          key: photoKey,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          excludeFromSemantics: true,
          cacheWidth: extent == null
              ? null
              : dashThumbDecodeWidth(context, extent),
          errorBuilder: (_, _, _) => Center(child: fallback),
        );
      case CategoryPictureKind.none:
        return Center(child: fallback);
    }
  }
}
