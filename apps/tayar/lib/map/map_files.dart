/// The map this phone holds: the branch's file, and the letters to print it in.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tayar/core/tayar_core.dart' show Stop;
import 'package:tayar/map/ride.dart';
import 'package:tayar/map/way.dart';
import 'package:tayar/providers.dart';

class MapFiles {
  const MapFiles({
    required this.tiles,
    required this.glyphs,
    required this.southWest,
    required this.northEast,
  });

  /// `file:` addresses, as MapLibre wants them.
  final String tiles;
  final String glyphs;

  final Spot southWest;
  final Spot northEast;

  bool holds(Spot s) =>
      s.$1 > southWest.$1 &&
      s.$1 < northEast.$1 &&
      s.$2 > southWest.$2 &&
      s.$2 < northEast.$2;
}

/// Where the map's own files are kept.
final mapFolderProvider = FutureProvider<Directory>((_) async {
  final app = await getApplicationSupportDirectory();
  return await Directory('${app.path}/map').create(recursive: true);
});

/// Null while this phone has no map: before the first one came, or when the
/// file is not one. The demo brings its own, a few streets of 6 October.
final mapFilesProvider = FutureProvider<MapFiles?>((ref) async {
  final (path, demo) = ref.watch(
    pictureProvider.select((p) => (p.mapPath, p.demo)),
  );
  if (path == null && !demo) return null;
  final folder = await ref.watch(mapFolderProvider.future);
  final file = demo
      ? await _keep(folder, 'demo.pmtiles', 'assets/map/demo.pmtiles')
      : File(path!);
  final area = await _area(file);
  if (area == null) return null;
  return MapFiles(
    tiles: '${file.uri}',
    glyphs: await _printLetters(folder),
    southWest: area.$1,
    northEast: area.$2,
  );
});

/// Fetching the branch's map. The core knows when there is nothing to fetch,
/// and never fetches it twice at once.
class MapFetch extends AsyncNotifier<void> {
  @override
  FutureOr<void> build() {}

  Future<void> fetch() async {
    if (state.isLoading) return;
    state = const AsyncLoading();
    state = await AsyncValue.guard(ref.read(tayarCoreProvider).fetchMap);
  }
}

final mapFetchProvider = AsyncNotifierProvider<MapFetch, void>(MapFetch.new);

/// Fetches the map by itself: once a rider is connected, and when the shop has
/// a new one. It is some megabytes of the rider's own data, so after a failure
/// it waits; but a rider opens the app for ten seconds at a time, and each time
/// it goes on where it broke off. Watch it once, over the app.
final mapKeeperProvider = Provider<void>((ref) {
  Timer? rest;
  Future<void> keep() async {
    if (rest != null || !ref.read(pictureProvider).connected) return;
    await ref.read(mapFetchProvider.notifier).fetch();
    if (!ref.mounted || !ref.read(mapFetchProvider).hasError) return;
    rest = Timer(const Duration(minutes: 3), () {
      rest = null;
      unawaited(keep());
    });
  }

  final life = AppLifecycleListener(
    onResume: () {
      rest?.cancel();
      rest = null;
      unawaited(keep());
    },
  );
  ref
    ..listen(pictureProvider, (_, _) => unawaited(keep()))
    ..onDispose(() {
      life.dispose();
      rest?.cancel();
    });
  scheduleMicrotask(keep);
});

/// Whether this phone can draw where that stop's bag goes now.
bool hasMapOf(WidgetRef ref, Stop stop) {
  final goal = ref.watch(goalProvider(stop.id));
  return goal != null &&
      (ref.watch(mapFilesProvider).value?.holds(goal.spot) ?? false);
}

/// The corners a map file says it covers (PMTiles 3, bytes 102 to 117).
Future<(Spot, Spot)?> _area(File file) async {
  try {
    final open = await file.open();
    try {
      final head = await open.read(127);
      if (head.length < 127 ||
          String.fromCharCodes(head.take(7)) != 'PMTiles' ||
          head[7] != 3) {
        return null;
      }
      final at = ByteData.sublistView(head, 102);
      double corner(int i) => at.getInt32(i * 4, Endian.little) / 1e7;
      return ((corner(1), corner(0)), (corner(3), corner(2)));
    } finally {
      await open.close();
    }
  } on FileSystemException {
    return null;
  }
}

const _fonts = ['Plex-Medium', 'Plex-Bold'];

/// The letters Plex has, 256 to a file, by the first one's number.
const _letters = [0, 256, 1536, 1792, 8192, 64256, 64512, 64768, 65024];

/// MapLibre reads letters from files, not from the app's bundle. Where Plex has
/// none the file is empty: one missing file, for one odd letter in one shop's
/// name, and MapLibre leaves out every name around it.
Future<String> _printLetters(Directory folder) async {
  final home = Directory('${folder.path}/glyphs');
  for (final font in _fonts) {
    await Directory('${home.path}/$font').create(recursive: true);
    for (var from = 0; from < 65536; from += 256) {
      final name = 'glyphs/$font/$from-${from + 255}.pbf';
      if (_letters.contains(from)) {
        await _keep(folder, name, 'assets/map/$name');
      } else {
        await File('${folder.path}/$name').create();
      }
    }
  }
  // Without the last slash: the style adds the rest.
  return '${home.uri}'.replaceFirst(RegExp(r'/$'), '');
}

/// A file of the app's own bundle, as a file. Written again when the app
/// brings another.
Future<File> _keep(Directory folder, String name, String asset) async {
  final file = File('${folder.path}/$name');
  final bytes = await rootBundle.load(asset);
  if (!file.existsSync() || file.lengthSync() != bytes.lengthInBytes) {
    await file.writeAsBytes(Uint8List.sublistView(bytes), flush: true);
  }
  return file;
}
