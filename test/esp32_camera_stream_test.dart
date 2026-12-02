import "dart:async";
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";

Esp32CameraBeacon beacon({int streamPort = 81}) => Esp32CameraBeacon(
  id: "44bd8decaf24",
  name: "Test camera",
  ip: "192.168.100.207",
  port: 80,
  streamPort: streamPort,
  firmware: "1.3.0",
  resolution: "640x480",
  frameSize: 10,
  quality: 12,
  framesPerSecond: 10,
  receivedAt: DateTime.now(),
);

/// Stands in for the camera's HTTP server, recording what the dashboard does.
class FakeCameraServer {
  final List<Uri> opened = [];
  final List<StreamController<List<int>>> connections = [];
  final List<bool> closed = [];

  Future<CameraStream> open(Uri uri) async {
    opened.add(uri);
    final controller = StreamController<List<int>>();
    connections.add(controller);
    closed.add(false);
    return CameraStream(
      bytes: controller.stream,
      close: () async {
        closed[connections.indexOf(controller)] = true;
        await controller.close();
      },
    );
  }
}

/// Lets the camera's asynchronous connection work finish.
Future<void> pump() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test("a camera does not stream until something watches it", () async {
    final server = FakeCameraServer();
    final camera = Esp32Camera(beacon(), openStream: server.open);
    addTearDown(camera.dispose);

    await pump();
    expect(server.opened, isEmpty);
    expect(camera.frame.value, isNull);

    camera.watch();
    await pump();

    expect(
      server.opened.single,
      Uri.parse("http://192.168.100.207:81/stream"),
    );
  });

  test("two viewers share one stream and the last one closes it", () async {
    final server = FakeCameraServer();
    final camera = Esp32Camera(beacon(), openStream: server.open);
    addTearDown(camera.dispose);

    camera.watch();
    await pump();
    camera.watch();
    await pump();
    expect(server.opened, hasLength(1));

    camera.unwatch();
    await pump();
    expect(server.closed.single, isFalse, reason: "one viewer is left");

    camera.unwatch();
    await pump();
    expect(server.closed.single, isTrue);
    expect(camera.framesPerSecond.value, 0);
  });

  test("frames from the stream become the camera's current frame", () async {
    final server = FakeCameraServer();
    final camera = Esp32Camera(beacon(), openStream: server.open);
    addTearDown(camera.dispose);

    camera.watch();
    await pump();
    server.connections.single.add([0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]);
    await pump();

    expect(
      camera.frame.value,
      Uint8List.fromList([0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]),
    );
  });

  test("a connection finishing after the last viewer leaves is closed", () async {
    final server = FakeCameraServer();
    final connection = Completer<CameraStream>();
    final camera = Esp32Camera(
      beacon(),
      openStream: (uri) => connection.future,
    );
    addTearDown(camera.dispose);

    camera.watch();
    await pump();
    camera.unwatch();
    await pump();

    connection.complete(await server.open(Uri.parse("http://192.168.100.207:81")));
    await pump();

    expect(server.closed.single, isTrue, reason: "nobody is watching");
    expect(camera.error, isNull);
  });

  test("a stream for an address the camera left is not used", () async {
    final server = FakeCameraServer();
    final connection = Completer<CameraStream>();
    final camera = Esp32Camera(
      beacon(),
      openStream: (uri) => connection.future,
    );
    addTearDown(camera.dispose);

    camera.watch();
    await pump();
    // The camera comes back with a different stream port mid-connect.
    camera.update(beacon(streamPort: 82));
    await pump();

    connection.complete(await server.open(Uri.parse("http://192.168.100.207:81")));
    await pump();

    expect(server.closed.single, isTrue);
    expect(camera.frame.value, isNull);
  });

  test("a watched camera reconnects when it comes back online", () async {
    final server = FakeCameraServer();
    final camera = Esp32Camera(beacon(), openStream: server.open);
    addTearDown(camera.dispose);

    camera.watch();
    await pump();
    camera.markOffline();
    await pump();
    expect(server.closed.single, isTrue);

    camera.update(beacon());
    await pump();
    expect(server.opened, hasLength(2));
  });

  test("disposing while connecting closes the connection when it arrives", () async {
    final server = FakeCameraServer();
    final connection = Completer<CameraStream>();
    final camera = Esp32Camera(
      beacon(),
      openStream: (uri) => connection.future,
    );

    camera.watch();
    await pump();
    camera.dispose();

    connection.complete(await server.open(Uri.parse("http://192.168.100.207:81")));
    await pump();

    expect(server.closed.single, isTrue);
  });

  test("a failed stream stops showing its last frame", () async {
    final server = FakeCameraServer();
    final camera = Esp32Camera(beacon(), openStream: server.open);
    addTearDown(camera.dispose);

    camera.watch();
    await pump();
    server.connections.single.add([0xFF, 0xD8, 1, 0xFF, 0xD9]);
    await pump();
    expect(camera.frame.value, isNotNull);

    server.connections.single.addError(Exception("wire cut"));
    await pump();

    expect(camera.frame.value, isNull, reason: "a frozen frame looks live");
    expect(camera.error, contains("failed"));
  });
}
