/// The picture section of the category dialog (the web's
/// `features/menu/category-image-field.tsx`).
///
/// Every category has a picture without anyone choosing one: the server
/// matches its name (then its items) against a built-in library, and falls
/// back to one of its items' pictures. This section shows which picture the
/// category has now and why, and lets the owner overrule it: pick a drawing
/// from the library, upload a picture of their own, or go back to automatic.
///
/// Each of the three writes at once (the dialog's Save is for the name and
/// the switch): the till shows the category's picture, so there is nothing
/// to stage. The section reads the category's row from the list, not from
/// the dialog's snapshot, so it shows the new picture as soon as the list is
/// read again.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiFilePart,
        Category,
        CategoryImageKind,
        SetCategoryImageRequest,
        UploadImageMultipart;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'asset_jobs.dart';
import 'category_picture.dart';
import 'menu_providers.dart';
import 'menu_queries.dart';

/// The picture's tile and the drawing in it (`size-16`, `size-10`).
const double _tile = 64;
const double _tileArt = 40;

/// A kind's cell in the library, the drawing in it (`size-9`), and the
/// grid's height cap (`max-h-64`).
const double _cellWidth = 112;
const double _cellHeight = 92;
const double _cellArt = 36;
const double _libraryHeight = 256;

// ── search ─────────────────────────────────────────────────────────────────

// Written as code points: vowel marks do not read in a source file.
// U+064B..U+065F and U+0670 are the marks, U+0640 the tatweel; U+0623,
// U+0625, U+0622 and U+0671 are the alef forms, folded to U+0627; U+0629
// (taa marbuta) to U+0647 (haa); U+0649 (alef maqsura) to U+064A (yaa).
final RegExp _marks = RegExp('[\u064B-\u065F\u0670\u0640]');
final RegExp _alefs = RegExp('[\u0623\u0625\u0622\u0671]');
final RegExp _spaces = RegExp(r'\s+');

/// [s] as the library's search compares it (`foldForSearch`): lower case,
/// and Arabic as people type it: no vowel marks or tatweel, one alef for
/// every alef, haa for taa marbuta, yaa for alef maqsura.
String foldForSearch(String s) => s
    .toLowerCase()
    .replaceAll(_marks, '')
    .replaceAll(_alefs, '\u0627')
    .replaceAll('\u0629', '\u0647')
    .replaceAll('\u0649', '\u064A')
    .replaceAll(_spaces, ' ')
    .trim();

/// A kind's name in [lang], else its English name (`kindName`).
String categoryKindName(CategoryImageKind kind, String lang) {
  final own = kind.nameTranslations[lang.split('-').first];
  return own is String && own.isNotEmpty ? own : kind.name;
}

/// The [kinds] a search for [query] keeps: it looks in the name, the key
/// and every translation, whatever the page's language.
List<CategoryImageKind> searchCategoryKinds(
  List<CategoryImageKind> kinds,
  String query,
) {
  final q = foldForSearch(query);
  if (q.isEmpty) return kinds;
  return [
    for (final k in kinds)
      if ([
        k.name,
        k.key.replaceAll('_', ' '),
        ...k.nameTranslations.values.whereType<String>(),
      ].any((n) => foldForSearch(n).contains(q)))
        k,
  ];
}

// ── state ──────────────────────────────────────────────────────────────────

/// The write in flight.
enum CategoryImageBusy { pick, upload, clear }

const Object _keep = Object();

/// What the section holds between frames.
@immutable
class CategoryImageState {
  const CategoryImageState({
    this.picking = false,
    this.query = '',
    this.busy,
    this.jobId,
    this.error,
  });

  /// The library is open.
  final bool picking;

  /// What the library's search box holds.
  final String query;

  final CategoryImageBusy? busy;

  /// The upload the server is preparing.
  final String? jobId;

  /// Said under the buttons (an upload's refusal).
  final String? error;

  bool get processing => jobId != null;

  CategoryImageState copyWith({
    bool? picking,
    String? query,
    Object? busy = _keep,
    Object? jobId = _keep,
    Object? error = _keep,
  }) => CategoryImageState(
    picking: picking ?? this.picking,
    query: query ?? this.query,
    busy: identical(busy, _keep) ? this.busy : busy as CategoryImageBusy?,
    jobId: identical(jobId, _keep) ? this.jobId : jobId as String?,
    error: identical(error, _keep) ? this.error : error as String?,
  );
}

/// The section's state and its three writes, for one category. It lives as
/// long as the dialog shows the section.
class CategoryImageController extends Notifier<CategoryImageState> {
  CategoryImageController(this.categoryId);

  final String categoryId;

  Timer? _poll;
  DateTime? _jobStarted;

  @override
  CategoryImageState build() {
    ref.onDispose(() => _poll?.cancel());
    return const CategoryImageState();
  }

  /// Opens or closes the library; it opens with an empty search.
  void togglePicking() =>
      state = state.copyWith(picking: !state.picking, query: '');

  void search(String query) => state = state.copyWith(query: query);

  /// Pins the category to the library's [key]. Answers null when it is
  /// done (the library closes), else the refusal's words (it stays open).
  Future<String?> pick(String key) async {
    if (state.busy != null) return null;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final invalidate = ref.menuInvalidate;
    state = state.copyWith(busy: CategoryImageBusy.pick, error: null);
    try {
      await api.menu.setCategoryImage(
        id: categoryId,
        body: SetCategoryImageRequest(catalogKey: key),
      );
      invalidate.catalog();
      if (ref.mounted) {
        state = state.copyWith(busy: null, picking: false, query: '');
      }
      return null;
    } on Object catch (e) {
      if (ref.mounted) state = state.copyWith(busy: null);
      return errorMessage(e, t);
    }
  }

  /// Back to automatic: the pick and the shop's own picture both go.
  /// Answers the refusal's words, or null when it is done.
  Future<String?> clear() async {
    if (state.busy != null) return null;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final invalidate = ref.menuInvalidate;
    state = state.copyWith(busy: CategoryImageBusy.clear, error: null);
    try {
      await api.menu.clearCategoryImage(id: categoryId);
      invalidate.catalog();
      if (ref.mounted) state = state.copyWith(busy: null);
      return null;
    } on Object catch (e) {
      if (ref.mounted) state = state.copyWith(busy: null);
      return errorMessage(e, t);
    }
  }

  /// Asks for a picture and uploads it. What is wrong with the file, and
  /// what the server refuses, is said under the buttons ([error]).
  Future<void> upload() async {
    if (state.busy != null || state.processing) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final invalidate = ref.menuInvalidate;
    final file = await ref.read(fileGatewayProvider).pickImage();
    if (file == null || !ref.mounted) return;
    final mime = file.mimeType ?? imageMimeOf(file.name);
    if (!mime.startsWith('image/')) {
      state = state.copyWith(error: t('uploader.notAnImage'));
      return;
    }
    if (file.bytes.length > maxPictureBytes) {
      state = state.copyWith(error: t('uploader.tooLarge'));
      return;
    }
    state = state.copyWith(busy: CategoryImageBusy.upload, error: null);
    try {
      final res = await api.uploads.uploadCategoryImage(
        categoryId: categoryId,
        body: UploadImageMultipart(
          image: ApiFilePart(
            field: 'image',
            filename: file.name,
            bytes: file.bytes,
            contentType: mime,
          ),
        ),
      );
      invalidate.catalog();
      if (!ref.mounted) return;
      state = state.copyWith(busy: null, picking: false, query: '');
      if (res.status == 'processing' && res.assetJobId.isNotEmpty) {
        _follow(res.assetJobId);
      }
    } on Object catch (e) {
      if (ref.mounted) {
        state = state.copyWith(busy: null, error: errorMessage(e, t));
      }
    }
  }

  void _follow(String jobId) {
    _poll?.cancel();
    _jobStarted = ref.read(clockProvider)();
    state = state.copyWith(jobId: jobId, error: null);
    unawaited(_check(jobId));
  }

  Future<void> _check(String jobId) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final invalidate = ref.menuInvalidate;
    final now = ref.read(clockProvider);
    try {
      final job = await api.assets.getJob(id: jobId);
      if (!ref.mounted || state.jobId != jobId) return;
      if (job.status == 'done' || job.status == 'failed') {
        state = state.copyWith(
          jobId: null,
          error: job.status == 'failed'
              ? job.error ?? t('uploader.processingFailed')
              : null,
        );
        invalidate.catalog();
        return;
      }
    } on Object {
      // A look that failed is not the job failing: look again.
      if (!ref.mounted || state.jobId != jobId) return;
    }
    if (now().difference(_jobStarted!) < assetPollLimit) {
      _poll = Timer(assetPollEvery, () => unawaited(_check(jobId)));
      return;
    }
    // Waited long enough: stop saying it is being prepared. The picture
    // shows the next time the list is read after it is ready.
    state = state.copyWith(jobId: null);
    invalidate.catalog();
  }
}

/// [CategoryImageController] by category id.
final categoryImageControllerProvider = NotifierProvider.autoDispose
    .family<CategoryImageController, CategoryImageState, String>(
      CategoryImageController.new,
    );

// ── the section ────────────────────────────────────────────────────────────

class CategoryImageField extends ConsumerWidget {
  const CategoryImageField({
    required this.orgId,
    required this.category,
    super.key,
  });

  /// Why the category shows the picture it shows.
  static const Key reasonKey = ValueKey('category-image-reason');

  /// The library's grid.
  static const Key libraryKey = ValueKey('category-image-library');

  /// The library's cell for the kind [key].
  static Key kindKey(String key) => ValueKey('category-image-kind-$key');

  final String orgId;

  /// The category as the dialog was opened with (the list's row wins).
  final Category category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final live =
        ref
            .watch(menuCategoriesProvider(orgId))
            .value
            ?.where((x) => x.id == category.id)
            .firstOrNull ??
        category;
    final image = live.resolvedImage;
    final shown = categoryPictureKind(image);
    final provider = categoryImageControllerProvider(category.id);
    final state = ref.watch(provider);
    final ctl = ref.read(provider.notifier);

    final chosen =
        image?.source == 'override_catalog' ||
        image?.source == 'override_upload';
    final reason = state.processing
        ? t('menu.categoryImage.processing')
        : shown == CategoryPictureKind.none
        ? t('menu.categoryImage.none')
        : chosen
        ? t('menu.categoryImage.chosen')
        : image?.source == 'item'
        ? t('menu.categoryImage.fromItem')
        : image?.matchedBy == 'items'
        ? t('menu.categoryImage.matchedItems')
        : t('menu.categoryImage.matchedName');

    Future<void> say(Future<String?> write) async {
      final refused = await write;
      if (refused != null && context.mounted) {
        DashToast.error(context, refused);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Text(
          t('menu.categoryImage.title'),
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        Row(
          spacing: Space.md,
          children: [
            Container(
              width: _tile,
              height: _tile,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: c.muted,
                borderRadius: BorderRadius.circular(Radii.control),
                border: Border.all(color: c.border),
              ),
              child: state.processing
                  ? Center(
                      child: SizedBox.square(
                        dimension: IconSize.lg,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.textSecondary,
                        ),
                      ),
                    )
                  : CategoryPicture(
                      image: image,
                      artSize: _tileArt,
                      decodeExtent: _tile,
                      fallback: DashIcon(
                        'image',
                        size: IconSize.lg,
                        color: c.textSecondary,
                      ),
                    ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xs / 2,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      reason,
                      key: reasonKey,
                      style: DashType.body.copyWith(color: c.textPrimary),
                    ),
                  ),
                  Text(
                    t('menu.categoryImage.hint'),
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            DashButton(
              label: t('menu.categoryImage.choose'),
              icon: 'layout-grid',
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              // About to open it: the library is read while the hand moves.
              onIntent: () => ref.warm(categoryImageLibraryProvider),
              onPressed: ctl.togglePicking,
            ),
            DashButton(
              label: t('menu.categoryImage.upload'),
              icon: 'upload',
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              loading: state.busy == CategoryImageBusy.upload,
              onPressed: state.processing ? null : ctl.upload,
            ),
            if (chosen)
              DashButton(
                label: t('menu.categoryImage.automatic'),
                icon: 'rotate-ccw',
                variant: DashButtonVariant.ghost,
                size: DashButtonSize.compact,
                loading: state.busy == CategoryImageBusy.clear,
                onPressed: () => say(ctl.clear()),
              ),
          ],
        ),
        if (state.error != null)
          Text(
            state.error!,
            style: DashType.small.copyWith(color: c.errorText),
          ),
        if (state.picking)
          CategoryImageLibrary(
            query: state.query,
            onQuery: ctl.search,
            selectedKey: shown == CategoryPictureKind.art
                ? image?.catalogKey
                : null,
            busy: state.busy == CategoryImageBusy.pick,
            onPick: (kind) => say(ctl.pick(kind.key)),
          ),
      ],
    );
  }
}

/// The built-in library: a search box over a grid of every kind. Also the
/// combined-category dialog's picker.
class CategoryImageLibrary extends ConsumerWidget {
  const CategoryImageLibrary({
    required this.query,
    required this.onQuery,
    required this.selectedKey,
    required this.busy,
    required this.onPick,
    super.key,
  });

  final String query;
  final ValueChanged<String> onQuery;

  /// The kind the category shows now.
  final String? selectedKey;

  /// A pick is being saved: no second one.
  final bool busy;
  final ValueChanged<CategoryImageKind> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final catalog = ref.watch(categoryImageLibraryProvider);
    final all = catalog.value?.kinds;

    final Widget body;
    if (all == null) {
      body = catalog.hasError
          ? DashErrorState(
              framed: false,
              message: errorMessage(catalog.error, t),
              onRetry: () => ref.invalidate(categoryImageLibraryProvider),
            )
          : SizedBox(
              height: _cellHeight,
              child: Center(
                child: SizedBox.square(
                  dimension: IconSize.lg,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.textSecondary,
                  ),
                ),
              ),
            );
    } else {
      final kinds = searchCategoryKinds(all, query);
      body = kinds.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.xl),
              child: Text(
                t('menu.categoryImage.noResults'),
                textAlign: TextAlign.center,
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: _libraryHeight),
              child: Semantics(
                container: true,
                label: t('menu.categoryImage.library'),
                child: GridView.builder(
                  key: CategoryImageField.libraryKey,
                  primary: false,
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: _cellWidth,
                    mainAxisExtent: _cellHeight,
                    crossAxisSpacing: Space.xs,
                    mainAxisSpacing: Space.xs,
                  ),
                  itemCount: kinds.length,
                  itemBuilder: (context, i) => _KindCell(
                    key: CategoryImageField.kindKey(kinds[i].key),
                    kind: kinds[i],
                    name: categoryKindName(kinds[i], t.lang),
                    selected: kinds[i].key == selectedKey,
                    enabled: !busy,
                    onPick: onPick,
                  ),
                ),
              ),
            );
    }

    return Container(
      padding: const EdgeInsets.all(Space.sm),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          DashSearchInput(
            value: query,
            onChanged: onQuery,
            placeholder: t('menu.categoryImage.search'),
          ),
          body,
        ],
      ),
    );
  }
}

/// One kind of the library: its drawing over its name. The one the category
/// shows now has an ink edge and a tick.
class _KindCell extends StatelessWidget {
  const _KindCell({
    required this.kind,
    required this.name,
    required this.selected,
    required this.enabled,
    required this.onPick,
    super.key,
  });

  final CategoryImageKind kind;
  final String name;
  final bool selected;
  final bool enabled;
  final ValueChanged<CategoryImageKind> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final radius = BorderRadius.circular(Radii.sm);
    return DashPressable(
      onTap: () => onPick(kind),
      enabled: enabled,
      selected: selected,
      semanticLabel: name,
      excludeChildSemantics: true,
      builder: (context, press) => Opacity(
        opacity: enabled ? 1 : 0.6,
        child: Container(
          padding: const EdgeInsets.all(Space.sm),
          decoration: BoxDecoration(
            color: selected || press.highlighted ? c.muted : null,
            borderRadius: radius,
            border: Border.all(
              color: selected ? c.textPrimary : Colors.transparent,
            ),
          ),
          foregroundDecoration: dashFocusRing(context, press, radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: CategoryArt(
                      art: (key: kind.key, url: kind.imageUrl),
                      size: _cellArt,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: Space.xs),
                  Expanded(
                    child: MadarClippedText(
                      name,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: DashType.small.copyWith(color: c.textPrimary),
                    ),
                  ),
                ],
              ),
              if (selected)
                PositionedDirectional(
                  top: 0,
                  end: 0,
                  child: DashIcon(
                    'check',
                    size: IconSize.xs,
                    color: c.textPrimary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
