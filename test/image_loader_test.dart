import "dart:convert";
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/widgets.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A real 1x1 JPEG, so the codec path is exercised rather than a mock.
  final validJpeg = base64Decode(
    "/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0a"
    "HBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAA"
    "AAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q==",
  );

  test("decodes a frame", () async {
    final loader = ImageLoader();

    await loader.load(validJpeg);

    expect(loader.hasImage, isTrue);
    expect(loader.isLoading, isFalse);
    loader.dispose();
  });

  test("recovers after a frame that fails to decode", () async {
    final loader = ImageLoader();

    await expectLater(
      loader.load(Uint8List.fromList([0xFF, 0xD8, 1, 2, 3])),
      throwsA(anything),
    );
    expect(loader.isLoading, isFalse, reason: "a bad frame must not wedge the loader");

    await loader.load(validJpeg);

    expect(loader.hasImage, isTrue);
    loader.dispose();
  });
}
