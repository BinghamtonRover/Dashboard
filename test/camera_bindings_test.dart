import "dart:typed_data";

import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";

void main() {
  /// Builds a video model without initializing the network, which is all the
  /// camera mapping touches.
  VideoModel video() => VideoModel();

  test("a mapped camera supplies frames to its rover view", () {
    final model = video();
    final frames = ValueNotifier<Uint8List?>(null);
    addTearDown(frames.dispose);

    model.setExternalFeed(
      CameraName.ROVER_FRONT,
      cameraId: "44bd8decaf24",
      title: "ESP32 cam AF24",
      frames: frames,
    );
    final feed = model.feeds[CameraName.ROVER_FRONT]!;

    expect(feed.isExternal, isTrue);
    expect(feed.externalTitle, "ESP32 cam AF24");
    expect(feed.details.status, CameraStatus.CAMERA_ENABLED);

    frames.value = Uint8List.fromList([1, 2, 3]);
    feed.updateFrame();

    expect(feed.hasFrame, isTrue);
    expect(feed.frameNotifier.value, [1, 2, 3]);
  });

  test("a camera going offline disconnects the view", () {
    final model = video();
    final frames = ValueNotifier<Uint8List?>(null);
    addTearDown(frames.dispose);
    model.setExternalFeed(
      CameraName.ROVER_FRONT,
      cameraId: "44bd8decaf24",
      title: "ESP32 cam AF24",
      frames: frames,
    );
    final feed = model.feeds[CameraName.ROVER_FRONT]!;

    frames.value = Uint8List.fromList([1, 2, 3]);
    feed.updateFrame();
    frames.value = null;

    expect(feed.details.status, CameraStatus.CAMERA_DISCONNECTED);
    expect(feed.hasFrame, isFalse);
  });

  test("unmapping a view returns it to the rover's camera", () {
    final model = video();
    final frames = ValueNotifier<Uint8List?>(null);
    addTearDown(frames.dispose);
    model.setExternalFeed(
      CameraName.ROVER_FRONT,
      cameraId: "44bd8decaf24",
      title: "ESP32 cam AF24",
      frames: frames,
    );

    model.setExternalFeed(CameraName.ROVER_FRONT);
    final feed = model.feeds[CameraName.ROVER_FRONT]!;

    expect(feed.isExternal, isFalse);
    expect(feed.details.status, CameraStatus.CAMERA_DISCONNECTED);
    expect(feed.frameCache, isNull);
  });

  test("the rover's own frames are ignored while a camera is mapped", () {
    final model = video();
    final frames = ValueNotifier<Uint8List?>(null);
    addTearDown(frames.dispose);
    model.setExternalFeed(
      CameraName.ROVER_FRONT,
      cameraId: "44bd8decaf24",
      title: "ESP32 cam AF24",
      frames: frames,
    );
    final feed = model.feeds[CameraName.ROVER_FRONT]!;

    feed.handleData(
      VideoData(
        id: "rover",
        details: CameraDetails(
          name: CameraName.ROVER_FRONT,
          status: CameraStatus.CAMERA_ENABLED,
        ),
        frame: [9, 9, 9],
      ),
    );

    expect(feed.frameCache, isNull, reason: "the mapped camera owns this view");
    expect(feed.isExternal, isTrue);
  });
}
