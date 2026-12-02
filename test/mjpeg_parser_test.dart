import "dart:math" as math;
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/data.dart";

/// Builds a JPEG-like frame: a start marker, a payload and an end marker.
///
/// The payload never contains 0xFF, so the only markers in a stream of these
/// are the ones this function writes.
Uint8List frame(int seed, int payload) {
  final bytes = Uint8List(payload + 4);
  bytes[0] = 0xFF;
  bytes[1] = 0xD8;
  for (var i = 0; i < payload; i++) {
    bytes[i + 2] = (seed + i) % 0xFF;
  }
  bytes[payload + 2] = 0xFF;
  bytes[payload + 3] = 0xD9;
  return bytes;
}

void main() {
  test("finds the same frames however the stream is chunked", () {
    // The camera's TCP stream is split at whatever size the network happens to
    // deliver, so every chunk size has to produce identical frames.
    final expected = [for (var i = 0; i < 8; i++) frame(i * 11, 2500)];
    final stream = [for (final image in expected) ...image];

    for (final size in [1, 2, 3, 5, 64, 1460, 100000]) {
      final parser = MjpegFrameParser();
      final frames = <Uint8List>[];
      for (var offset = 0; offset < stream.length; offset += size) {
        frames.addAll(
          parser.add(
            stream.sublist(offset, math.min(offset + size, stream.length)),
          ),
        );
      }
      expect(frames, expected, reason: "chunk size $size");
    }
  });

  test("keeps a partial frame across chunks, then completes it", () {
    final parser = MjpegFrameParser();
    final image = frame(3, 100);
    final frames = <Uint8List>[];

    for (var offset = 0; offset < image.length; offset += 17) {
      frames.addAll(
        parser.add(
          image.sublist(offset, math.min(offset + 17, image.length)),
        ),
      );
      if (offset + 17 < image.length) {
        expect(frames, isEmpty, reason: "nothing is complete yet");
      }
    }

    expect(frames, [image]);
  });

  test("ignores bytes before the start marker", () {
    final parser = MjpegFrameParser();
    final image = frame(5, 40);

    expect(parser.add([1, 2, 3, 4, ...image]), [image]);
  });

  test("does not hand out a view into its own buffer", () {
    // The parser reuses its buffer, so a returned frame must be its own copy.
    final parser = MjpegFrameParser();
    final input = frame(1, 32);
    final expected = Uint8List.fromList(input);

    final frames = parser.add(input);
    input.fillRange(0, input.length, 0);

    expect(frames.single, expected);
  });

  test("drops a frame that never ends instead of buffering forever", () {
    final parser = MjpegFrameParser();

    parser.add([0xFF, 0xD8]);
    expect(
      parser.add(Uint8List(MjpegFrameParser.maxBufferedBytes + 16)),
      isEmpty,
    );

    expect(parser.add(frame(2, 64)), hasLength(1));
  });

  test("forgets a partial frame on reset", () {
    final parser = MjpegFrameParser();
    final image = frame(7, 50);

    parser.add(image.sublist(0, 20));
    parser.reset();

    expect(parser.add(image), [image]);
  });
}
