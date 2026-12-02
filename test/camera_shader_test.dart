import "dart:async";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/widgets.dart";

/// Builds a [size] square frame split into four solid quadrants:
/// red, green, blue and yellow, clockwise from the top left.
Future<ui.Image> quadrantImage(int size) async {
  final bytes = Uint8List(size * size * 4);
  final half = size ~/ 2;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final top = y < half;
      final left = x < half;
      final color = switch ((top, left)) {
        (true, true) => [255, 0, 0],
        (true, false) => [0, 255, 0],
        (false, true) => [0, 0, 255],
        (false, false) => [255, 255, 0],
      };
      final index = (y * size + x) * 4;
      bytes[index] = color[0];
      bytes[index + 1] = color[1];
      bytes[index + 2] = color[2];
      bytes[index + 3] = 255;
    }
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    bytes,
    size,
    size,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// Builds a [size] square frame filled with one grey level.
Future<ui.Image> flatImage(int size, int level) async {
  final bytes = Uint8List(size * size * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = level;
    bytes[i + 1] = level;
    bytes[i + 2] = level;
    bytes[i + 3] = 255;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    bytes,
    size,
    size,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// Draws [source] through the camera shader at [width] by [height] pixels and
/// returns the result, so the shader can be checked without a display.
Future<ByteData> applyShader(
  ui.Image source,
  int width,
  int height,
) async {
  final program = await ui.FragmentProgram.fromAsset(sharpenShaderAsset);
  final shader = program.fragmentShader()
    ..setFloat(0, width.toDouble())
    ..setFloat(1, height.toDouble())
    ..setFloat(2, source.width.toDouble())
    ..setFloat(3, source.height.toDouble())
    ..setFloat(4, sharpenStops)
    ..setImageSampler(0, source);

  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..shader = shader,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData();
  picture.dispose();
  image.dispose();
  return data!;
}

/// The red, green and blue channels of a painted pixel.
List<int> pixelAt(ByteData data, int width, int x, int y) {
  final index = (y * width + x) * 4;
  return [
    data.getUint8(index),
    data.getUint8(index + 1),
    data.getUint8(index + 2),
  ];
}

/// Fails unless every channel of [actual] is within [tolerance] of [expected].
void expectColor(List<int> actual, List<int> expected, {int tolerance = 60}) {
  for (var channel = 0; channel < 3; channel++) {
    expect(
      (actual[channel] - expected[channel]).abs(),
      lessThanOrEqualTo(tolerance),
      reason: "expected $expected but was $actual",
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("the sharpening shader leaves the picture where it was", () async {
    // The frame is drawn at its own size, so every quadrant of the output must
    // still hold the colour it started with.
    const size = 32;
    final source = await quadrantImage(size);
    addTearDown(source.dispose);

    final data = await applyShader(source, size, size);

    expectColor(pixelAt(data, size, size ~/ 4, size ~/ 4), [255, 0, 0]);
    expectColor(pixelAt(data, size, size * 3 ~/ 4, size ~/ 4), [0, 255, 0]);
    expectColor(pixelAt(data, size, size ~/ 4, size * 3 ~/ 4), [0, 0, 255]);
    expectColor(pixelAt(data, size, size * 3 ~/ 4, size * 3 ~/ 4), [255, 255, 0]);
  });

  test("the sharpening shader leaves a flat frame alone", () async {
    // Sharpening amplifies differences, so a flat frame is where a mistake
    // shows up as bright speckle instead of a flat picture.
    final source = await flatImage(16, 120);
    addTearDown(source.dispose);

    final data = await applyShader(source, 16, 16);
    for (final point in [(8, 8), (1, 1), (14, 14)]) {
      expectColor(pixelAt(data, 16, point.$1, point.$2), [120, 120, 120], tolerance: 6);
    }
  });

  test("the sharpening shader keeps a black frame black", () async {
    final source = await flatImage(24, 0);
    addTearDown(source.dispose);

    final data = await applyShader(source, 24, 24);
    for (final point in [(12, 12), (2, 2), (21, 21)]) {
      expectColor(pixelAt(data, 24, point.$1, point.$2), [0, 0, 0], tolerance: 12);
    }
  });
}
