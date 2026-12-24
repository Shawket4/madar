import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/widgets/widgets.dart';

/// The camera's window: calls back with every code it reads.
typedef ScanView = Widget Function({required ValueChanged<String> onCode});

/// The phone's camera. A test hands over a code instead.
final scanViewProvider = Provider<ScanView>(
  (_) =>
      ({required onCode}) => _Camera(onCode),
);

/// Opens this app's page in the phone's own settings.
final phoneSettingsProvider = Provider<Future<void> Function()>(
  (_) => Geolocator.openAppSettings,
);

/// What became of the camera.
enum CameraIs {
  opening,
  open,

  /// The phone said no once: it can be asked again.
  refused,

  /// It said no for good: only the phone's own settings allow it now.
  blocked,
  broken,
}

/// The camera itself. It runs while the window is in front, and no longer.
class CameraNotifier extends Notifier<CameraIs> {
  final scanner = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    // Opened here, under a guard: some phones fail in ways the plugin's own
    // start lets out.
    autoStart: false,
  );
  bool _asked = false;
  bool _away = false;

  @override
  CameraIs build() {
    final life = AppLifecycleListener(onShow: _back, onHide: _hide);
    ref.onDispose(() {
      life.dispose();
      unawaited(scanner.dispose());
    });
    scheduleMicrotask(open);
    return CameraIs.opening;
  }

  Future<void> open() async {
    if (!ref.mounted) return;
    state = CameraIs.opening;
    var is_ = CameraIs.broken;
    try {
      await scanner.start();
      is_ = switch (scanner.value.error?.errorCode) {
        null => CameraIs.open,
        MobileScannerErrorCode.permissionDenied =>
          _asked ? CameraIs.blocked : CameraIs.refused,
        _ => CameraIs.broken,
      };
    } on Object {
      // Said on the screen; there is a way in without a camera.
    }
    _asked = true;
    if (ref.mounted) state = is_;
  }

  /// The rider goes to the phone's settings; the camera is tried again when
  /// they are back.
  Future<void> settings() async {
    _away = true;
    await ref.read(phoneSettingsProvider)();
  }

  void _back() {
    if (_away || state == CameraIs.open) unawaited(open());
    _away = false;
  }

  void _hide() {
    if (state == CameraIs.open) unawaited(scanner.stop());
  }
}

final NotifierProvider<CameraNotifier, CameraIs> cameraProvider =
    NotifierProvider.autoDispose(CameraNotifier.new);

class _Camera extends ConsumerWidget {
  const _Camera(this.onCode);

  final ValueChanged<String> onCode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(cameraProvider);
    final camera = ref.read(cameraProvider.notifier);
    return Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(
          controller: camera.scanner,
          onDetect: (found) {
            final code = found.barcodes.firstOrNull?.rawValue;
            if (code != null) onCode(code);
          },
          placeholderBuilder: (_) => const CameraGround(),
          errorBuilder: (_, _) => const CameraGround(),
        ),
        if (now == CameraIs.open || now == CameraIs.opening)
          const CameraCorners()
        else
          CameraProblem(
            now,
            onAgain: () => unawaited(camera.open()),
            onSettings: () => unawaited(camera.settings()),
          ),
      ],
    );
  }
}

/// The window before the camera opens.
class CameraGround extends StatelessWidget {
  const CameraGround({super.key});

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: context.madarColors.chrome);
}

/// Four corners to aim with.
class CameraCorners extends StatelessWidget {
  const CameraCorners({super.key});

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: CustomPaint(size: Size.infinite, painter: _Corners()),
  );
}

class _Corners extends CustomPainter {
  const _Corners();

  @override
  void paint(Canvas canvas, Size size) {
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.shortestSide * .66,
      height: size.shortestSide * .66,
    );
    const arm = 22.0;
    const r = Radii.sheet;
    final path = Path();
    for (final (x, y) in [(1, 1), (-1, 1), (-1, -1), (1, -1)]) {
      final at = Offset(
        x > 0 ? box.left : box.right,
        y > 0 ? box.top : box.bottom,
      );
      path
        ..moveTo(at.dx, at.dy + y * (r + arm))
        ..lineTo(at.dx, at.dy + y * r)
        ..quadraticBezierTo(at.dx, at.dy, at.dx + x * r, at.dy)
        ..lineTo(at.dx + x * (r + arm), at.dy);
    }
    Paint pen(double width, Color ink) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = ink;
    canvas
      ..drawPath(path, pen(8, MadarColors.light.chrome.withValues(alpha: .35)))
      ..drawPath(path, pen(5, Colors.white));
  }

  @override
  bool shouldRepaint(_Corners old) => false;
}

/// The camera did not open: why, in words, and what to do.
class CameraProblem extends ConsumerWidget {
  const CameraProblem(
    this.camera, {
    required this.onAgain,
    required this.onSettings,
    super.key,
  });

  final CameraIs camera;
  final VoidCallback onAgain;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (words, act, onTap) = switch (camera) {
      CameraIs.refused => (
        'tayar.scan.camera',
        'tayar.scan.camera_allow',
        onAgain,
      ),
      CameraIs.blocked => (
        'tayar.scan.camera_blocked',
        'tayar.map.settings',
        onSettings,
      ),
      _ => ('tayar.scan.no_camera', 'tayar.again', onAgain),
    };
    return InkGround(
      builder: (context) {
        final c = context.madarColors;
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.all(Space.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: Space.lg,
              children: [
                MadarGlyphIcon(MadarGlyph.camera, size: 40, color: c.onChrome),
                Text(
                  ref.tr(words),
                  textAlign: TextAlign.center,
                  style: Faces.line.copyWith(color: c.onChrome),
                ),
                MadarButton(
                  label: ref.tr(act),
                  size: MadarButtonSize.tool,
                  onTap: onTap,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
