import "dart:async";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/widgets.dart";

/// Builds a solid [size] by [size] image whose red channel is [red].
Future<ui.Image> solid(int red, {int size = 8}) async {
  final pixels = Uint8List(size * size * 4);
  for (var i = 0; i < pixels.length; i += 4) {
    pixels[i] = red;
    pixels[i + 3] = 255;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    size,
    size,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

/// The red channel of an image's first pixel.
Future<int> redOf(ui.Image image) async {
  final data = await image.toByteData();
  return data!.getUint8(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("decodes a frame once for every viewer", () async {
    var decodes = 0;
    final decoder = FrameDecoder(
      decode: (bytes) async {
        decodes++;
        return solid(200);
      },
    );
    final first = ImageLoader(decoder: decoder);
    final second = ImageLoader(decoder: decoder);
    final bytes = Uint8List.fromList([1, 2, 3]);

    await first.load(bytes);
    await second.load(bytes);

    expect(decodes, 1, reason: "the same frame must not be decoded twice");
    expect(await redOf(first.image!), 200);
    expect(await redOf(second.image!), 200);

    // Each loader owns its handle: disposing one leaves the other working.
    first.dispose();
    expect(await redOf(second.image!), 200);
    second.dispose();
  });

  test("decodes each new frame separately", () async {
    var decodes = 0;
    final decoder = FrameDecoder(
      decode: (bytes) async {
        decodes++;
        return solid(bytes.first);
      },
    );
    final loader = ImageLoader(decoder: decoder);

    await loader.load(Uint8List.fromList([10]));
    await loader.load(Uint8List.fromList([20]));

    expect(decodes, 2);
    expect(await redOf(loader.image!), 20);
    loader.dispose();
  });

  test("keeps recent frames so interleaved cameras still share them", () async {
    // Two cameras' tiles decode as their frames arrive, and the cameras' rover
    // views decode the same frames a few milliseconds later. A one-frame cache
    // would miss every time.
    var decodes = 0;
    final decoder = FrameDecoder(
      decode: (bytes) async {
        decodes++;
        return solid(bytes.first);
      },
    );
    final tileA = ImageLoader(decoder: decoder);
    final viewA = ImageLoader(decoder: decoder);
    final tileB = ImageLoader(decoder: decoder);
    final a = Uint8List.fromList([10]);
    final b = Uint8List.fromList([20]);

    await tileA.load(a);
    await tileB.load(b);
    await viewA.load(a);

    expect(decodes, 2, reason: "A is decoded once despite B in between");
    expect(await redOf(viewA.image!), 10);
    tileA.dispose();
    tileB.dispose();
    viewA.dispose();
  });

  test("shows the newest frame that arrived during a decode", () async {
    final gate = Completer<void>();
    var decodes = 0;
    final decoder = FrameDecoder(
      decode: (bytes) async {
        decodes++;
        if (decodes == 1) {
          await gate.future;
        }
        return solid(bytes.first);
      },
    );
    final loader = ImageLoader(decoder: decoder);

    final loading = loader.load(Uint8List.fromList([10]));
    await loader.load(Uint8List.fromList([20]));
    expect(loader.isLoading, isTrue);

    gate.complete();
    await loading;

    expect(decodes, 2);
    expect(await redOf(loader.image!), 20, reason: "the newest frame wins");
    loader.dispose();
  });

  test("drops a queued frame when a decode fails", () async {
    final gate = Completer<void>();
    var decodes = 0;
    final decoder = FrameDecoder(
      decode: (bytes) async {
        decodes++;
        if (bytes.first == 0) {
          await gate.future;
          throw const FormatException("damaged frame");
        }
        return solid(bytes.first);
      },
    );
    final loader = ImageLoader(decoder: decoder);

    final loading = loader.load(Uint8List.fromList([0]));
    final failure = expectLater(loading, throwsA(isA<FormatException>()));
    await loader.load(Uint8List.fromList([30]));

    gate.complete();
    await failure;
    expect(loader.isLoading, isFalse);

    await loader.load(Uint8List.fromList([40]));
    expect(await redOf(loader.image!), 40);
    expect(decodes, 2, reason: "the frame queued behind the failure is dropped");
    loader.dispose();
  });

  test("disposes the frame it replaces", () async {
    final decoder = FrameDecoder(decode: (bytes) async => solid(bytes.first));
    final loader = ImageLoader(decoder: decoder);

    await loader.load(Uint8List.fromList([10]));
    final first = loader.image!;

    await loader.load(Uint8List.fromList([20]));

    expect(first.toByteData, throwsA(anything));
    loader.dispose();
  });
}
