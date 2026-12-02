import "dart:async";
import "dart:math" as math;
import "dart:ui" as ui;

import "package:flutter/foundation.dart";
import "package:flutter/material.dart";

import "package:rover_dashboard/data.dart";

/// The shader asset that sharpens a camera frame at its own size.
const String sharpenShaderAsset = "shaders/camera_rcas.frag";

/// How sharp the shader is, in stops. Zero is the sharpest.
const double sharpenStops = 0.2;

/// Draws a camera frame the way the user asked to see it.
///
/// The frame can be sharpened at its own size, mirrored on either axis, and
/// rotated in quarter turns. Everything here only affects what the dashboard
/// draws: the frames the camera sends are untouched.
class CameraFrameView extends StatefulWidget {
  /// The decoded frame to draw.
  final ui.Image image;

  /// How this camera's feed should be presented.
  final Esp32CameraDisplay display;

  /// Creates a view of [image] with the given [display] settings.
  const CameraFrameView({required this.image, required this.display, super.key});

  @override
  State<CameraFrameView> createState() => _CameraFrameViewState();
}

class _CameraFrameViewState extends State<CameraFrameView> {
  /// The compiled sharpening program, shared by every camera on this dashboard.
  ///
  /// It is loaded once and kept, because compiling it again for each tile and
  /// each frame would cost far more than drawing with it.
  static Future<ui.FragmentProgram?>? _program;

  ui.FragmentShader? _shader;

  /// Loads the shader, or gives up and draws the frame unprocessed.
  static Future<ui.FragmentProgram?> _loadProgram() =>
      _program ??= ui.FragmentProgram.fromAsset(sharpenShaderAsset).then<ui.FragmentProgram?>(
        (program) => program,
        onError: (Object error, StackTrace _) {
          if (kDebugMode) {
            debugPrint("Could not load the sharpening shader: $error");
          }
          return null;
        },
      );

  @override
  void initState() {
    super.initState();
    if (widget.display.nativeAa) {
      unawaited(_prepareShader());
    }
  }

  @override
  void didUpdateWidget(covariant CameraFrameView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.display.nativeAa && _shader == null) {
      unawaited(_prepareShader());
    }
  }

  Future<void> _prepareShader() async {
    final program = await _loadProgram();
    if (!mounted || program == null) {
      return;
    }
    setState(() => _shader = program.fragmentShader());
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  /// The size the frame is drawn at, fitted inside [constraints].
  ///
  /// A sharpened feed stops at its own size: the shader adds detail, it does
  /// not enlarge the picture, so a larger box leaves it at 1:1.
  Size _drawnSize(BoxConstraints constraints) {
    final image = Size(
      widget.image.width.toDouble(),
      widget.image.height.toDouble(),
    );
    final maxWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : image.width;
    final maxHeight = constraints.maxHeight.isFinite ? constraints.maxHeight : image.height;
    final scale = math.min(
      math.min(maxWidth / image.width, maxHeight / image.height),
      1.0,
    );
    return image * (scale.isFinite && scale > 0 ? scale : 1);
  }

  Widget _frame() {
    final shader = widget.display.nativeAa ? _shader : null;
    if (shader == null) {
      return RawImage(image: widget.image, fit: BoxFit.contain);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = _drawnSize(constraints);
        return Center(
          child: SizedBox.fromSize(
            size: size,
            child: CustomPaint(
              painter: _SharpeningPainter(
                image: widget.image,
                shader: shader,
                size: size,
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final display = widget.display;
    var result = _frame();
    // Mirroring is applied outside the rotation so that "horizontal" means left
    // to right as the user sees it, not as the sensor captured it.
    if (display.mirrorHorizontal || display.mirrorVertical) {
      result = Transform.scale(
        scaleX: display.mirrorHorizontal ? -1 : 1,
        scaleY: display.mirrorVertical ? -1 : 1,
        child: result,
      );
    }
    if (display.quarterTurns % 4 != 0) {
      result = RotatedBox(quarterTurns: display.quarterTurns % 4, child: result);
    }
    return result;
  }
}

/// Draws a decoded frame through the sharpening shader.
class _SharpeningPainter extends CustomPainter {
  final ui.Image image;
  final ui.FragmentShader shader;
  final Size size;

  const _SharpeningPainter({
    required this.image,
    required this.shader,
    required this.size,
  });

  @override
  void paint(Canvas canvas, Size size) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, image.width.toDouble())
      ..setFloat(3, image.height.toDouble())
      ..setFloat(4, sharpenStops)
      ..setImageSampler(0, image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _SharpeningPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.shader != shader ||
      oldDelegate.size != size;
}
