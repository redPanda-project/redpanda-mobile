import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The camera with its frame. The camera runs as long as this is built.
class ScanView extends StatefulWidget {
  final bool useCamera;
  final ValueChanged<String> onCode;

  const ScanView({super.key, required this.useCamera, required this.onCode});

  @override
  State<ScanView> createState() => _ScanViewState();
}

class _ScanViewState extends State<ScanView> with WidgetsBindingObserver {
  MobileScannerController? _controller;

  /// The app was left, as for a visit to the settings of the phone. The
  /// question for the permission does not count: it would be asked again.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    if (!widget.useCamera) return;
    // Started here and not by the scanner widget: left again at once (the
    // other side of the switch), its start would fail uncaught.
    _controller = MobileScannerController(autoStart: false);
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  void _start() {
    unawaited(
      _controller!.start().catchError((Object e) {
        debugPrint('Starting the camera failed (${e.runtimeType})');
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasHidden = true;
    } else if (state == AppLifecycleState.resumed && _wasHidden) {
      _wasHidden = false;
      // The permission may have been given meanwhile.
      if (_controller?.value.error?.errorCode ==
          MobileScannerErrorCode.permissionDenied) {
        _start();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      if (barcode.rawValue case final code?) {
        widget.onCode(code);
        break; // Only process the first valid code
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = (constraints.maxWidth - 96).clamp(0.0, 280.0);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          // Full width: the column would be as narrow as its widest child.
          child: SizedBox(
            width: double.infinity,
            child: Column(
              children: [
                CustomPaint(
                  foregroundPainter: _Corners(AppColors.of(context).brand),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(32),
                      child: ColoredBox(
                        color: AppColors.scanBox,
                        child: SizedBox.square(
                          dimension: side,
                          child: controller == null
                              ? const Center(child: CircularProgressIndicator())
                              : MobileScanner(
                                  controller: controller,
                                  onDetect: _onDetect,
                                  errorBuilder: (context, error) =>
                                      _CameraError(error),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                const Text(
                  'Point at your contact’s code',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.onContact,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'They find it under plus, Show my code',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: AppColors.onScanSoft),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CameraError extends StatelessWidget {
  final MobileScannerException error;

  const _CameraError(this.error);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Text(
          error.errorCode == MobileScannerErrorCode.permissionDenied
              ? 'Allow the camera in the settings of your phone to scan a code.'
              : 'The camera is not available.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, color: AppColors.onContact),
        ),
      ),
    );
  }
}

class _Corners extends CustomPainter {
  final Color color;

  const _Corners(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    const length = 56.0, radius = Radius.circular(38);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;
    final path = Path()
      ..moveTo(0, length)
      ..lineTo(0, radius.y)
      ..arcToPoint(Offset(radius.x, 0), radius: radius)
      ..lineTo(length, 0);
    // The same corner, mirrored into all four.
    for (final (x, y) in const [
      (1.0, 1.0),
      (-1.0, 1.0),
      (1.0, -1.0),
      (-1.0, -1.0),
    ]) {
      canvas
        ..save()
        ..translate(x < 0 ? size.width : 0, y < 0 ? size.height : 0)
        ..scale(x, y)
        ..drawPath(path, paint)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_Corners old) => old.color != color;
}
