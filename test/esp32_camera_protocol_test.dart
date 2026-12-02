import "dart:convert";
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/data.dart";

void main() {
  // Mirrors exactly what sendBeacon() writes on the ESP32.
  const beaconJson = """
{"proto":"burt-cam","v":1,"id":"a4cf12b3e8d0","name":"ESP32 cam 1BDC",
 "ip":"192.168.100.207","port":80,"streamPort":81,"fw":"1.3.0","res":"640x480",
 "framesize":10,"quality":12,"fps":9}
""";

  group("Esp32CameraBeacon", () {
    test("parses a beacon broadcast by the firmware", () {
      final beacon = Esp32CameraBeacon.tryParse(utf8.encode(beaconJson));

      expect(beacon, isNotNull);
      expect(beacon!.id, "a4cf12b3e8d0");
      expect(beacon.name, "ESP32 cam 1BDC");
      expect(beacon.ip, "192.168.100.207");
      expect(beacon.port, 80);
      expect(beacon.streamPort, 81);
      expect(beacon.firmware, "1.3.0");
      expect(beacon.resolution, "640x480");
      expect(beacon.frameSize, 10);
      expect(beacon.quality, 12);
      expect(beacon.framesPerSecond, 9);
    });

    test("ignores datagrams that are not camera beacons", () {
      expect(Esp32CameraBeacon.tryParse(utf8.encode("hello")), isNull);
      expect(Esp32CameraBeacon.tryParse(utf8.encode("{}")), isNull);
      expect(
        Esp32CameraBeacon.tryParse(
          utf8.encode(beaconJson.replaceFirst("burt-cam", "some-other-thing")),
        ),
        isNull,
      );
      expect(
        Esp32CameraBeacon.tryParse(
          utf8.encode(beaconJson.replaceFirst('"v":1', '"v":2')),
        ),
        isNull,
      );
    });

    test("ignores beacons with no identity or address", () {
      expect(
        Esp32CameraBeacon.tryParse(
          utf8.encode(beaconJson.replaceFirst('"id":"a4cf12b3e8d0"', '"id":""')),
        ),
        isNull,
      );
      expect(
        Esp32CameraBeacon.tryParse(
          utf8.encode(
            beaconJson.replaceFirst('"ip":"192.168.100.207"', '"ip":""'),
          ),
        ),
        isNull,
      );
    });

    test("builds the URLs the firmware serves", () {
      final beacon = Esp32CameraBeacon.tryParse(utf8.encode(beaconJson))!;

      expect(beacon.streamUri.toString(), "http://192.168.100.207:81/stream");
      // Dart drops the implicit :80 when the URI is stringified.
      expect(beacon.statusUri.toString(), "http://192.168.100.207/status");
      expect(
        beacon.controlUriFor(Esp32CameraControl.quality, 18).toString(),
        "http://192.168.100.207/control?var=quality&val=18",
      );
      expect(
        beacon.controlUriFor(Esp32CameraControl.frameSize, 10).toString(),
        "http://192.168.100.207/control?var=framesize&val=10",
      );
    });

    test("streams from the main port when the firmware does not report one", () {
      final oldBeacon = Esp32CameraBeacon.tryParse(
        utf8.encode(beaconJson.replaceFirst('"streamPort":81,', '')),
      );

      expect(oldBeacon, isNotNull);
      expect(oldBeacon!.streamPort, 80);
      expect(oldBeacon.streamUri.toString(), "http://192.168.100.207/stream");
    });
  });

  group("Esp32CameraStatus", () {
    test("reads the supported sizes from a status response", () {
      final status = Esp32CameraStatus.fromJson({
        "camera": true,
        "framesize": 10,
        "resolution": "640x480",
        "quality": 12,
        "fps": 9,
        "sizes": [
          [5, "240x240"],
          [10, "640x480"],
          [11, "800x600"],
        ],
      });

      expect(status, isNotNull);
      expect(status!.cameraReady, isTrue);
      expect(status.frameSize, 10);
      expect(status.resolution, "640x480");
      expect(status.sizes.map((size) => size.value), [5, 10, 11]);
      expect(status.sizes[1].label, "640x480");
    });

    test("rejects a response without a frame size", () {
      expect(Esp32CameraStatus.fromJson({"camera": true}), isNull);
    });
  });

  group("MjpegFrameParser", () {
    final firstFrame = <int>[0xFF, 0xD8, 1, 2, 3, 4, 0xFF, 0xD9];
    final secondFrame = <int>[0xFF, 0xD8, 9, 8, 7, 0xFF, 0xD9];

    test("extracts one frame from one chunk", () {
      final frames = MjpegFrameParser().add(firstFrame);

      expect(frames, hasLength(1));
      expect(frames.single, Uint8List.fromList(firstFrame));
    });

    test("extracts frames split across many network chunks", () {
      final parser = MjpegFrameParser();
      final stream = <int>[
        0x00,
        0x00,
        ...firstFrame,
        ...secondFrame,
      ];
      final frames = <Uint8List>[];
      for (final byte in stream) {
        frames.addAll(parser.add([byte]));
      }

      expect(frames, hasLength(2));
      expect(frames[0], Uint8List.fromList(firstFrame));
      expect(frames[1], Uint8List.fromList(secondFrame));
    });

    test("keeps a partial frame until its end marker arrives", () {
      final parser = MjpegFrameParser();
      final firstHalf = firstFrame.sublist(0, 5);

      expect(parser.add(firstHalf), isEmpty);
      final frames = parser.add(firstFrame.sublist(5));

      expect(frames, hasLength(1));
      expect(frames.single, Uint8List.fromList(firstFrame));
    });

    test("ignores bytes between frames, like multipart boundaries", () {
      final parser = MjpegFrameParser();
      final frames = parser.add([
        0x2D, 0x2D, 0x31, 0x32, 0x33, 0x0D, 0x0A,
        ...firstFrame,
        0x0D, 0x0A,
      ]);

      expect(frames, hasLength(1));
      expect(frames.single, Uint8List.fromList(firstFrame));
    });
  });
}
