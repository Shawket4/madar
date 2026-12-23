/// A branch's kitchen as data (the web's `features/kitchen/{api,kitchen}.ts`):
/// its sections (`kitchen_stations`), which categories and items each takes,
/// where orders go, its screens, and what would go wrong.
///
/// Everything is saved with the narrow kitchen calls (a section, one category,
/// one item, the mode), never as a whole plan: a branch's routing changes only
/// where someone changed it.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The query-key paths (the web's Orval keys start with the path).
abstract final class KitchenPaths {
  static const String kitchen = '/kitchen';
  static const String stations = '/kitchen/stations';
  static const String routingMode = '/kitchen/routing-mode';
  static const String routes = '/kitchen/routes';
  static const String plan = '/branch-plan';
  static const String categories = '/categories';
  static const String items = '/menu-items';
}

final kitchenStationsProvider = FutureProvider.autoDispose
    .family<List<KitchenStation>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(KitchenPaths.stations));
      return ref.watch(apiProvider).kitchen.listStations(branchId: branchId);
    });

final kitchenRoutingModeProvider = FutureProvider.autoDispose
    .family<RoutingModeResponse, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(KitchenPaths.routingMode));
      return ref.watch(apiProvider).kitchen.getRoutingMode(branchId: branchId);
    });

final kitchenRoutesProvider = FutureProvider.autoDispose
    .family<StationRoutes, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(KitchenPaths.routes));
      return ref.watch(apiProvider).kitchen.listRoutes(branchId: branchId);
    });

/// Read only: the branch's screens and the items cooking per section. Never
/// saved from here.
final kitchenPlanProvider = FutureProvider.autoDispose
    .family<BranchPlanView, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(KitchenPaths.plan));
      return ref.watch(apiProvider).branchPlan.getPlan(branchId: branchId);
    });

final kitchenCategoriesProvider = FutureProvider.autoDispose
    .family<List<Category>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(KitchenPaths.categories));
      return ref.watch(apiProvider).menu.listCategories(orgId: orgId);
    });

final kitchenItemsProvider = FutureProvider.autoDispose
    .family<List<MenuItem>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(KitchenPaths.items));
      return ref.watch(apiProvider).menu.listMenuItems(orgId: orgId);
    });

/// Sections, routes, the mode and the branch's plan follow any change. Take
/// the bus before the write's await.
void invalidateKitchen(RealtimeBus bus) =>
    bus.invalidate(const [KitchenPaths.kitchen, KitchenPaths.plan]);

/// The routing modes; `auto` is the stored null.
const List<String> kitchenModes = ['auto', 'kds', 'till', 'both', 'off'];

String kitchenModeLabel(Translator t, String mode) =>
    kitchenModes.contains(mode) ? t('kitchen.mode.$mode') : mode;

/// `getTranslatedName`: the Arabic name in an Arabic UI when there is one.
String kitchenName(String name, Object? translations, String lang) {
  final v = translations is Map ? translations['ar'] : null;
  return lang.startsWith('ar') && v is String ? v : name;
}

const int _printerPort = 9100;
final RegExp _ipv4 = RegExp(
  r'^(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}$',
);

typedef KitchenPrinter = ({String ip, int port});

/// "192.168.1.50" or "192.168.1.50:9101"; empty = no printer. [ok] false = not
/// an address.
({bool ok, KitchenPrinter? printer}) parsePrinter(String text) {
  final s = text.trim();
  if (s.isEmpty) return (ok: true, printer: null);
  final parts = s.split(':');
  if (parts.length > 2 || !_ipv4.hasMatch(parts[0])) {
    return (ok: false, printer: null);
  }
  if (parts.length == 1) {
    return (ok: true, printer: (ip: parts[0], port: _printerPort));
  }
  final port = RegExp(r'^\d+$').hasMatch(parts[1])
      ? int.tryParse(parts[1])
      : null;
  return port != null && port >= 1 && port <= 65535
      ? (ok: true, printer: (ip: parts[0], port: port))
      : (ok: false, printer: null);
}

String printerText(KitchenStation s) {
  final ip = s.printerIp?.trim() ?? '';
  if (ip.isEmpty) return '';
  final port = s.printerPort;
  return port == null || port == _printerPort ? ip : '$ip:$port';
}

/// Category or item id to the section it goes to; a route to a section that is
/// gone counts as none, as on the till.
class KitchenRoutes {
  KitchenRoutes(List<KitchenStation> sections, StationRoutes? routes) {
    final live = {for (final s in sections) s.id};
    for (final r in routes?.categories ?? const []) {
      if (live.contains(r.stationId)) byCategory[r.categoryId] = r.stationId;
    }
    for (final r in routes?.items ?? const []) {
      if (live.contains(r.stationId)) byItem[r.menuItemId] = r.stationId;
    }
  }

  final Map<String, String> byCategory = {};
  final Map<String, String> byItem = {};
}

enum KitchenWarning {
  /// Orders go to screens only, so sections' printers stay silent.
  printerSilent,
  noScreen,
  noCatchAll,
}

/// [mode] is what applies now (auto already resolved by the server).
/// [screens] null = not known.
List<KitchenWarning> kitchenWarnings(
  String mode,
  List<KitchenStation> sections,
  int? screens,
) {
  final active = [
    for (final s in sections)
      if (s.isActive) s,
  ];
  if (mode.isEmpty || mode == 'off' || active.isEmpty) return const [];
  return [
    if (mode == 'kds' && active.any((s) => printerText(s).isNotEmpty))
      KitchenWarning.printerSilent,
    if (screens == 0 && (mode == 'kds' || mode == 'both'))
      KitchenWarning.noScreen,
    if (!active.any((s) => s.isDefault)) KitchenWarning.noCatchAll,
  ];
}

/// What a section's dialog saves.
typedef SectionInput = ({
  String name,
  bool isDefault,
  bool isActive,
  Set<String> categoryIds,
  KitchenPrinter? printer,
});

/// Saves a section, then only the categories whose tick moved. [onSaved] hands
/// the section back as soon as it exists, so a try again after a failed
/// category edits it instead of making a second one.
Future<void> saveSection(
  KitchenApi api, {
  required String branchId,
  required KitchenStation? section,
  required Set<String> before,
  required SectionInput input,
  required void Function(KitchenStation) onSaved,
}) async {
  final name = input.name.trim();
  // Only sent when it changes: an older order of things is never rewritten.
  final isDefault = input.isDefault == (section?.isDefault ?? false)
      ? null
      : input.isDefault;
  final had = section?.printerIp?.trim() ?? '';
  final printer = input.printer;
  final printerMoved =
      (printer?.ip ?? '') != had ||
      (printer != null &&
          printer.port != (section?.printerPort ?? _printerPort));
  final KitchenStation saved;
  if (section == null) {
    saved = await api.createStation(
      body: CreateStationRequest(
        branchId: branchId,
        name: name,
        isActive: input.isActive,
        isDefault: isDefault,
        printerIp: printer?.ip,
        printerPort: printer?.port,
      ),
    );
  } else {
    final clears = printerMoved && printer == null;
    saved = await api.updateStation(
      id: section.id,
      body: UpdateStationRequest(
        name: name,
        isActive: input.isActive,
        isDefault: isDefault,
        printerIp: printerMoved ? printer?.ip : null,
        printerPort: printerMoved ? printer?.port : null,
        // Without the flag the server reads null as "unchanged".
        nullClears: clears ? true : null,
        explicitNulls: clears
            ? const {'printer_ip', 'printer_port', 'printer_brand'}
            : const {},
      ),
    );
  }
  onSaved(saved);
  for (final c in input.categoryIds.difference(before)) {
    await api.putCategoryRoute(
      body: CategoryRouteInput(
        branchId: branchId,
        categoryId: c,
        stationId: saved.id,
      ),
    );
  }
  for (final c in before.difference(input.categoryIds)) {
    await api.deleteCategoryRoute(branchId: branchId, categoryId: c);
  }
}
