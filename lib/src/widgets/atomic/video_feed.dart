import "dart:async";
import "dart:collection";
import "dart:typed_data";
import "dart:ui" as ui;
import "package:flutter/material.dart";

import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";
import "package:rover_dashboard/src/widgets/atomic/video_settings.dart";
import "package:rover_dashboard/widgets.dart";

/// Decodes JPEG frames, sharing the work when a frame is shown more than once.
///
/// A camera's tile and a rover view mapped to that camera show the same frames.
/// Decoding each frame twice doubles the cost for no benefit, so the decoder
/// keeps the frame it decoded last and hands out clones of it. Every caller gets
/// its own handle, so disposing one does not affect the other, and the decoder
/// releases its own handle once a newer frame replaces it.
class FrameDecoder {
  /// Creates a decoder, optionally with a replacement decode for tests.
  FrameDecoder({Future<ui.Image> Function(Uint8List bytes)? decode})
    : _decode = decode ?? decodeJpeg;

  /// The decoder shared by every video feed.
  static final FrameDecoder instance = FrameDecoder();

  final Future<ui.Image> Function(Uint8List bytes) _decode;

  /// How many recent frames stay decoded.
  ///
  /// Three covers the usual case: a camera's tile and its mapped rover view
  /// decode the same frame a few milliseconds apart, with other cameras'
  /// frames arriving in between.
  static const int cacheSize = 3;

  /// Recently decoded frames, oldest first, keyed by the frame's bytes.
  ///
  /// Identity keys matter: every viewer of a frame gets the same byte object,
  /// and two frames with equal contents are still different pictures.
  final Map<Uint8List, Future<ui.Image>> _frames =
      LinkedHashMap<Uint8List, Future<ui.Image>>.identity();

  /// Decodes [bytes], reusing the decode of the same frame if it is recent.
  ///
  /// The caller owns the returned handle and must dispose it when done; the
  /// decoder keeps its own handle for as long as the frame stays in the cache.
  Future<ui.Image> decode(Uint8List bytes) {
    final cached = _frames.remove(bytes);
    if (cached != null) {
      // Re-insert it so the least recently used frame is evicted first.
      _frames[bytes] = cached;
      return cached.then((image) => image.clone());
    }
    final pending = _decode(bytes);
    _frames[bytes] = pending;
    if (_frames.length > cacheSize) {
      final oldest = _frames.keys.first;
      final dropped = _frames.remove(oldest);
      if (dropped != null) {
        // Everyone who wanted that frame has already cloned it, so the decoder
        // can release its handle once the decode settles.
        unawaited(
          dropped.then((image) => image.dispose(), onError: (Object _) {}),
        );
      }
    }
    return pending.then((image) => image.clone());
  }

  /// Decodes one frame at its own size.
  static Future<ui.Image> decodeJpeg(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }
}

/// A helper class to load and manage resources used by a [ui.Image].
///
/// To use:
/// - Call [load] with your image data
/// - Pass [image] to a [RawImage] widget, if it isn't null
/// - Call [dispose] to release all resources used by the image.
///
/// It is safe to call [load] or [dispose] multiple times, and replacing [image]
/// disposes the frame it replaced.
class ImageLoader extends ChangeNotifier {
  /// Creates a loader that decodes frames through [decoder].
  ImageLoader({FrameDecoder? decoder})
    : _decoder = decoder ?? FrameDecoder.instance;

  final FrameDecoder _decoder;

  ui.Image? _image;

  /// The `dart:ui` instance of the current frame.
  ui.Image? get image => _image;

  /// The `dart:ui` instance of the current frame.
  set image(ui.Image? value) {
    if (identical(_image, value)) {
      return;
    }
    final previous = _image;
    _image = value;
    previous?.dispose();
    notifyListeners();
  }

  /// Whether this loader has been initialized.
  bool get hasImage => image != null;

  /// Whether a frame is currently loading.
  bool get isLoading => _loading;

  bool _loading = false;

  /// The newest frame that arrived while another one was being decoded.
  ///
  /// Only the last one is kept: a video feed wants the newest picture, not every
  /// picture that arrived while it was busy.
  Uint8List? _next;

  bool _disposed = false;

  /// Processes [bytes] and stores the result in [image].
  ///
  /// If a frame is already being decoded, this returns immediately, and the
  /// newest frame is decoded once that finishes.
  Future<void> load(List<int> bytes) async {
    if (_disposed) {
      return;
    }
    final frame = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (isLoading) {
      _next = frame;
      return;
    }
    _loading = true;
    try {
      var current = frame;
      while (true) {
        final decoded = await _decoder.decode(current);
        if (_disposed) {
          decoded.dispose();
          return;
        }
        image = decoded;
        final next = _next;
        _next = null;
        if (next == null) {
          return;
        }
        current = next;
      }
    } finally {
      _next = null;
      _loading = false;
    }
  }

  /// Disposes all the resources associated with the current frame.
  @override
  void dispose() {
    _disposed = true;
    _next = null;
    final previous = _image;
    _image = null;
    previous?.dispose();
    super.dispose();
  }

  @override
  void notifyListeners() {
    // prevent notifying listeners after the loader is no longer in use
    if (hasListeners) {
      super.notifyListeners();
    }
  }
}

/// Displays frames of a video feed.
class VideoFeed extends StatefulWidget {
  /// The index of this view
  final int index;

  /// The video feed for the viewer
  final VideoFeedModel videoFeed;

  /// Const constructor for 
  const VideoFeed({required this.index, required this.videoFeed, super.key});

  @override
  State<VideoFeed> createState() => _VideoFeedState();
}

/// The logic for updating a [VideoFeed].
/// 
/// This widget listens to [VideoFeedModel] to sync its framerate with other [VideoFeed]s.
/// On every update, this widget grabs the frame from [VideoFeedModel.frameNotifier], decodes it,
/// renders it, then replaces the old frame. The key is that all the image processing logic is
/// done off-screen while the old frame remains on-screen. When the frame is processed, it quickly
/// replaces the old frame. That way, the user sees one continuous video instead of a flickering
/// image.
class _VideoFeedState extends State<VideoFeed> {
  VideoFeedModel get videoFeed => widget.videoFeed;

	/// A helper class responsible for managing and loading an image.
	final imageLoader = ImageLoader();

  late final VideoFeedSettings settings = VideoFeedSettings(
    zoom: videoFeed.details.zoom.toDouble(),
    pan: videoFeed.details.pan.toDouble(),
    tilt: videoFeed.details.tilt.toDouble(),
    focus: videoFeed.details.focus.toDouble(),
    autofocus: videoFeed.details.autofocus,
  );

  /// Whether there is a frame ready to display
  ///
  /// A view fed by an ESP32 camera does not depend on the rover's video
  /// program, so only the mapped feed needs that connection.
  bool get isReady =>
      imageLoader.hasImage &&
      videoFeed.details.status == CameraStatus.CAMERA_ENABLED &&
      (videoFeed.isExternal || models.sockets.video.isConnected);

  /// The error status of the camera
  String get errorMessage {
    if (videoFeed.isExternal) {
      if (videoFeed.details.status == CameraStatus.CAMERA_ENABLED) {
        return videoFeed.hasFrame ? "Loading feed..." : "Starting camera...";
      }
      return "${videoFeed.externalTitle ?? 'The camera'} is offline";
    }
    if (!models.sockets.video.isConnected) return "The video program is not connected";
    switch (videoFeed.details.status) {
      case CameraStatus.CAMERA_LOADING:
        return "Camera is loading...";
      case CameraStatus.CAMERA_STATUS_UNDEFINED:
        return "Unknown error";
      case CameraStatus.CAMERA_DISCONNECTED:
        return "Camera is not connected";
      case CameraStatus.CAMERA_DISABLED:
        return "Camera is disabled.\nClick the settings icon to enabled it.";
      case CameraStatus.CAMERA_NOT_RESPONDING:
        return "Camera is not responding";
      case CameraStatus.FRAME_TOO_LARGE:
        return "Camera is reading too much detail\nReduce the quality or resolution";
      case CameraStatus.CAMERA_HAS_NO_NAME:
        return "Camera has no name\nChange lib/src/utils/constants.dart on the video Pi";
      case CameraStatus.CAMERA_ENABLED:
        if (videoFeed.hasFrame) {
          return "Loading feed...";
        } else {
          return "Starting camera...";
        }
    }
    return "Unknown error";
  }

  @override
  void initState() {
    videoFeed.frameNotifier.addListener(onImageUpdate);
    models.sockets.video.connectionStatus.addListener(onVideoConnectionChanged);
    // A mapped camera is mirrored and rotated from the cameras page, so this
    // view has to repaint when that changes, even while it is not sending
    // frames.
    models.cameras.addListener(onVideoConnectionChanged);
    syncWatchedCamera();
    super.initState();
  }

  @override
  void dispose() {
    videoFeed.frameNotifier.removeListener(onImageUpdate);
    models.sockets.video.connectionStatus.removeListener(onVideoConnectionChanged);
    models.cameras.removeListener(onVideoConnectionChanged);
    stopWatchingCamera();

    imageLoader.dispose();
    settings.dispose();
    super.dispose();
  }

  void onVideoConnectionChanged() {
    syncWatchedCamera();
    setState(() {});
  }

  /// The ESP32 camera whose stream this view is keeping open, if any.
  String? _watchedCameraId;

  /// Opens the mapped camera's stream while this view is on screen.
  ///
  /// A camera only streams while something watches it, so the view has to say
  /// when it appears, disappears, or is mapped to a different camera.
  void syncWatchedCamera() {
    final id = videoFeed.externalCameraId;
    if (id == _watchedCameraId) {
      return;
    }
    final previous = _watchedCameraId;
    _watchedCameraId = id;
    if (previous != null) {
      models.cameras.cameras[previous]?.unwatch();
    }
    if (id != null) {
      models.cameras.cameras[id]?.watch();
    }
  }

  /// Releases the mapped camera when this view goes away.
  void stopWatchingCamera() {
    final id = _watchedCameraId;
    _watchedCameraId = null;
    if (id != null) {
      models.cameras.cameras[id]?.unwatch();
    }
  }

  Future<void> onImageUpdate() async {
    final frame = videoFeed.frameNotifier.value;
    if (videoFeed.details.status != CameraStatus.CAMERA_ENABLED) {
      imageLoader.image = null;
    }
    if (frame == null || frame.isEmpty) {
      return;
    }
    // The loader queues the newest frame if one is already being decoded, so
    // frames that arrive during a decode are not thrown away here.
    try {
      await imageLoader.load(frame);
    } on Exception {
      // A damaged frame is dropped; the next one repaints the view.
    }
  }

  Widget _buildChild(BuildContext context) => isReady
    ? Row(
        children: [
          ListenableBuilder(
            listenable: settings,
            builder: (context, _) => AnimatedContainer(
              curve: Curves.easeInOut,
              duration: const Duration(milliseconds: 250),
              height: double.infinity,
              width: settings.isOpened ? 200 : 0,
              child: VideoSettingsWidget(
                settings,
                id: videoFeed.id,
                details: videoFeed.details,
              ),
            ),
          ),
          Expanded(
            child: InteractiveViewer(
              // A mapped ESP32 camera keeps its display settings here, so it
              // is sharpened, mirrored and rotated the same way it is on the
              // cameras page. The rover's own feeds are drawn as they arrive.
              child: CameraFrameView(
                image: imageLoader.image!,
                display: models.cameras.displayFor(videoFeed.externalCameraId),
              ),
            ),
          ),
        ],
      )
    : Center(child: Text(errorMessage, textAlign: TextAlign.center));

  @override
  Widget build(BuildContext context) => Container(
    color: context.colorScheme.brightness == Brightness.light
        ? Colors.blueGrey
        : Colors.blueGrey[700],
    child: Column(
      children: [
        ValueListenableBuilder(
          valueListenable: widget.videoFeed.hasFrameStatus,
          builder: (context, hasFrame, __) => Row(
            children: [
              // Zoom, pan, tilt and the camera settings dialog all talk to the
              // rover's video program, so they are hidden for mapped feeds.
              if (!videoFeed.isExternal)
                IconButton(
                  onPressed: () => settings.isOpened = !settings.isOpened,
                  icon: const Icon(Icons.tune),
                ),
              Text(
                videoFeed.isExternal
                    ? "${videoFeed.cameraName.humanName} \u00b7 ${videoFeed.externalTitle}"
                    : videoFeed.cameraName.humanName,
              ),
              const Spacer(),
              ValueListenableBuilder(
                valueListenable: widget.videoFeed.framesPerSecond,
                builder: (context, fps, _) => Text("$fps FPS"),
              ),
              if (hasFrame) ...[
                const SizedBox(width: 5),
                IconButton(
                  tooltip: "Save current frame (lower quality)",
                  icon: const Icon(Icons.add_a_photo),
                  onPressed: () => models.video.saveFrame(videoFeed.cameraName),
                ),
              ],
              const SizedBox(width: 5),
              if (!videoFeed.isExternal)
                IconButton(
                  icon: const Icon(Icons.settings),
                  onPressed: () async => showDialog(
                    context: context,
                    builder: (_) => CameraDetailsEditor(
                      details: videoFeed.details,
                      id: videoFeed.id,
                    ),
                  ),
                ),
              ViewsSelector(index: widget.index),
            ],
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: imageLoader,
            builder: (context, _) => _buildChild(context),
          ),
        ),
      ],
    ),
  );
}
