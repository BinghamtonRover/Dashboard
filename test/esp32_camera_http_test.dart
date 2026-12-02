import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";
import "package:rover_dashboard/widgets.dart";

/// A real 1x1 JPEG, so the whole path parses and decodes a real image.
final Uint8List jpeg = base64Decode(
  "/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0a"
  "HBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAA"
  "AAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q==",
);

/// A beacon pointing at a loopback test server.
Esp32CameraBeacon beaconFor(int streamPort) => Esp32CameraBeacon(
  id: "44bd8decaf24",
  name: "Loopback camera",
  ip: "127.0.0.1",
  port: 1,
  streamPort: streamPort,
  firmware: "test",
  resolution: "1x1",
  frameSize: 0,
  quality: 12,
  framesPerSecond: 1,
  receivedAt: DateTime.now(),
);

void main() {
  test("the real HTTP path serves every viewer from one connection", () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    var frames = 0;

    server.listen((request) async {
      requests++;
      final response = request.response;
      // Send each frame as it is written, like the camera's chunked firmware.
      response.bufferOutput = false;
      response.statusCode = 200;
      response.headers.contentType = ContentType(
        "multipart",
        "x-mixed-replace",
        parameters: {"boundary": "123"},
      );
      response.write("--123\r\nContent-Type: image/jpeg\r\n\r\n");
      response.add(jpeg);
      response.write("\r\n--123--\r\n");
      await response.flush();

      // Keep sending like a camera, so there is something to stop reading.
      Future<void> keepStreaming() async {
        while (true) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          try {
            response.add(jpeg);
            await response.flush();
          } catch (_) {
            return;
          }
        }
      }

      unawaited(keepStreaming());
    });

    final camera = Esp32Camera(beaconFor(server.port));
    addTearDown(camera.dispose);

    final received = Completer<void>();
    camera.frame.addListener(() {
      frames++;
      if (!received.isCompleted && camera.frame.value != null) {
        received.complete();
      }
    });

    camera.watch();
    camera.watch();
    await received.future.timeout(const Duration(seconds: 5));

    expect(requests, 1, reason: "two viewers share one HTTP stream");
    expect(camera.frame.value, jpeg);

    // The bytes are a real JPEG, not just something the parser accepted.
    final loader = ImageLoader();
    await loader.load(camera.frame.value!);
    expect(loader.hasImage, isTrue);
    loader.dispose();

    camera.unwatch();
    camera.unwatch();

    // The camera keeps sending, but the dashboard must stop reading frames once
    // the last viewer has gone (the fake-opener tests assert it also closes the
    // connection).
    final before = frames;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(frames, before);
  });

  test("a camera that refuses the stream reports its error", () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response.statusCode = 503;
      request.response.write("camera restarting");
      request.response.close();
    });

    final camera = Esp32Camera(beaconFor(server.port));
    addTearDown(camera.dispose);
    camera.watch();

    for (var i = 0; i < 100 && camera.error == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(camera.error, contains("503"));
    expect(camera.frame.value, isNull);
  });
}
