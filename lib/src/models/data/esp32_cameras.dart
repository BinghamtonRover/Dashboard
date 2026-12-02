import "dart:async";
import "dart:convert";
import "dart:io";

import "package:flutter/foundation.dart";
import "package:http/http.dart" as http;

import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";
import "package:rover_dashboard/services.dart";

/// A single ESP32 camera found on the network.
///
/// One of these is created for every camera that announces itself. It keeps the
/// latest beacon, the live MJPEG stream, and the camera's reported status, and
/// it is the model behind one tile on the cameras page.
class Esp32Camera extends ChangeNotifier {
  /// Creates a camera from its first beacon.
  ///
  /// It does not connect until something watches it; see [watch]. [openStream]
  /// replaces the HTTP connection in tests.
  Esp32Camera(
    this._beacon, {
    Future<CameraStream> Function(Uri uri)? openStream,
  })  : _openStream = openStream ?? _requestStream,
        lastSeen = DateTime.now() {
    _framesTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tickFrames());
  }

  Esp32CameraBeacon _beacon;

  /// The most recent beacon from this camera.
  Esp32CameraBeacon get beacon => _beacon;

  /// The camera's stable identity, derived from its MAC address.
  String get id => _beacon.id;

  /// The camera's name, as reported by the camera.
  String get name => _beacon.name;

  /// The address shown to the user, like `192.168.100.207:80`.
  String get address => "${_beacon.ip}:${_beacon.port}";

  /// The last time a beacon was received from this camera.
  DateTime lastSeen;

  Esp32CameraStatus? _status;

  /// The camera's full state, once it has answered a status request.
  Esp32CameraStatus? get status => _status;

  bool _online = true;

  /// Whether the camera is still broadcasting beacons.
  bool get isOnline => _online;

  /// The most recent error talking to this camera, if any.
  String? error;

  /// The latest decoded JPEG frame, or null before the first frame arrives.
  final ValueNotifier<Uint8List?> frame = ValueNotifier(null);

  /// Frames per second received from the camera's stream.
  final ValueNotifier<int> framesPerSecond = ValueNotifier(0);

  final MjpegFrameParser _parser = MjpegFrameParser();
  final Future<CameraStream> Function(Uri uri) _openStream;
  Future<void> Function()? _closeStream;
  StreamSubscription<List<int>>? _stream;
  Timer? _reconnectTimer;
  Timer? _framesTimer;
  bool _connecting = false;
  int _frameCount = 0;
  DateTime? _lastFrameAt;

  /// How long a stream can go without a frame before it is treated as dead.
  ///
  /// A camera that restarts mid-stream can leave the connection open without
  /// ever sending another frame; without this the tile would freeze silently.
  static const Duration streamTimeout = Duration(seconds: 5);

  /// How long to wait for the camera to accept a stream connection.
  ///
  /// Without this, a camera that dropped off the network can leave an attempt
  /// hanging for over a minute, and every reconnect waits behind it.
  static const Duration connectTimeout = Duration(seconds: 5);

  /// How many widgets are currently showing this camera's feed.
  ///
  /// The stream only runs while at least one is: with nobody watching, sending
  /// and decoding frames would cost the camera and the network for no picture.
  int _viewers = 0;

  /// Starts streaming for a viewer. Every call must be balanced by [unwatch].
  void watch() {
    _viewers++;
    if (_viewers == 1) {
      unawaited(connect());
    }
  }

  /// Stops streaming once the last viewer lets go.
  ///
  /// The last frame is kept, not cleared: a view that opens again shows the
  /// picture it had until the camera's next frame arrives, and the camera's
  /// status stays as it was instead of flickering to disconnected.
  void unwatch() {
    if (_viewers == 0) {
      return;
    }
    _viewers--;
    if (_viewers > 0) {
      return;
    }
    _stopStream();
    _frameCount = 0;
    framesPerSecond.value = 0;
    notifyListeners();
  }

  /// Connects to the camera's MJPEG stream if it is not already connected.
  Future<void> connect() async {
    if (_connecting || _stream != null || !_online || _viewers == 0) {
      return;
    }
    _connecting = true;
    final uri = _beacon.streamUri;
    CameraStream? opened;
    try {
      opened = await _openStream(uri);
      // The camera may have moved, gone away, or lost its last viewer while the
      // connection was being made. A stream for an address the camera no longer
      // has must not take over.
      if (!_online || _viewers == 0 || uri != _beacon.streamUri) {
        await opened.close();
        _scheduleReconnect();
        return;
      }
      _closeStream = opened.close;
      _parser.reset();
      _lastFrameAt = DateTime.now();
      _stream = opened.bytes.listen(
        _handleChunk,
        onError: (Object _) => _handleStreamClosed("The camera stream failed"),
        onDone: _handleStreamClosed,
        cancelOnError: true,
      );
      error = null;
      notifyListeners();
    } catch (exception) {
      error = "Could not open the camera stream: $exception";
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  /// Opens the camera's MJPEG endpoint over HTTP.
  ///
  /// This uses `dart:io`'s client rather than `package:http` because the stream
  /// never ends on its own: closing it has to abort the connection, and only
  /// [HttpClient.close] can be forced. A graceful close would wait for a camera
  /// that keeps sending frames.
  ///
  /// The timeout is here rather than around the call so that a camera that
  /// answers too late still has its connection closed: `Future.timeout` alone
  /// does not cancel the request it timed out on.
  static Future<CameraStream> _requestStream(Uri uri) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      final response = await request.close().timeout(connectTimeout);
      if (response.statusCode != 200) {
        throw Exception("camera answered HTTP ${response.statusCode}");
      }
      return CameraStream(
        bytes: response,
        close: () async {
          client.close(force: true);
        },
      );
    } on Exception catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  /// Handles a new beacon, reconnecting if the camera moved or came back.
  void update(Esp32CameraBeacon next) {
    final moved = next.ip != _beacon.ip ||
        next.port != _beacon.port ||
        next.streamPort != _beacon.streamPort;
    final wasOffline = !_online;

    _beacon = next;
    lastSeen = DateTime.now();
    _online = true;

    if (moved || wasOffline) {
      _stopStream();
      unawaited(connect());
    }
    if (_status == null) {
      unawaited(refreshStatus());
    }
    notifyListeners();
  }

  /// Marks the camera offline after its beacons stop.
  void markOffline() {
    if (!_online) {
      return;
    }
    _online = false;
    _stopStream();
    frame.value = null;
    framesPerSecond.value = 0;
    notifyListeners();
  }

  /// Changes the camera's resolution.
  Future<void> setFrameSize(int frameSize) => _sendControl(
    Esp32CameraControl.frameSize,
    frameSize,
    onSuccess: () => _beacon = _beacon.copyWith(frameSize: frameSize),
  );

  /// Changes the camera's JPEG quality. Lower numbers are sharper, 5 to 63.
  Future<void> setQuality(int quality) => _sendControl(
    Esp32CameraControl.quality,
    quality,
    onSuccess: () => _beacon = _beacon.copyWith(quality: quality),
  );

  /// Reads the camera's status, including the resolutions it supports.
  Future<void> refreshStatus() async {
    try {
      final response = await http
          .get(_beacon.statusUri)
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) {
        return;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        return;
      }
      final next = Esp32CameraStatus.fromJson(decoded);
      if (next == null) {
        return;
      }
      _status = next;
      notifyListeners();
    } catch (_) {
      // Status is a convenience; the beacon already drives the UI, and the next
      // beacon or control change will try again.
    }
  }

  Future<void> _sendControl(
    Esp32CameraControl control,
    int value, {
    required void Function() onSuccess,
  }) async {
    try {
      final response = await http
          .get(_beacon.controlUriFor(control, value))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) {
        throw Exception("HTTP ${response.statusCode}");
      }
      onSuccess();
      error = null;
      await refreshStatus();
    } catch (exception) {
      error = "Could not set ${control.key} to $value: $exception";
    }
    notifyListeners();
  }

  void _handleChunk(List<int> chunk) {
    for (final image in _parser.add(chunk)) {
      frame.value = image;
      _lastFrameAt = DateTime.now();
      _frameCount++;
    }
  }

  void _handleStreamClosed([String? message]) {
    _stream = null;
    final close = _closeStream;
    _closeStream = null;
    if (close != null) {
      unawaited(close());
    }
    // A frozen last frame would look like a live picture. Clear it so the tile
    // shows the camera's error until a new frame arrives.
    frame.value = null;
    _frameCount = 0;
    framesPerSecond.value = 0;
    if (message != null) {
      error = message;
    }
    if (_online) {
      _scheduleReconnect();
    }
    notifyListeners();
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    if (!_online || _viewers == 0) {
      return;
    }
    _reconnectTimer = Timer(const Duration(seconds: 3), () => unawaited(connect()));
  }

  void _stopStream() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    unawaited(_stream?.cancel());
    _stream = null;
    final close = _closeStream;
    _closeStream = null;
    if (close != null) {
      unawaited(close());
    }
    _lastFrameAt = null;
    _parser.reset();
  }

  void _tickFrames() {
    framesPerSecond.value = _frameCount;
    _frameCount = 0;

    final lastFrameAt = _lastFrameAt;
    if (_stream != null &&
        lastFrameAt != null &&
        DateTime.now().difference(lastFrameAt) > streamTimeout) {
      error = "The camera stream stopped sending frames";
      _stopStream();
      frame.value = null;
      _frameCount = 0;
      framesPerSecond.value = 0;
      _scheduleReconnect();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _viewers = 0;
    _framesTimer?.cancel();
    _stopStream();
    frame.dispose();
    framesPerSecond.dispose();
    super.dispose();
  }
}

/// A live MJPEG stream from a camera.
///
/// Opening a stream is separate from [Esp32Camera] so that its connection
/// lifecycle can be tested without a camera on the network.
class CameraStream {
  /// The bytes the camera sends, as they arrive.
  final Stream<List<int>> bytes;

  /// Closes the connection and releases whatever it holds.
  final Future<void> Function() close;

  /// Creates a stream handle.
  const CameraStream({required this.bytes, required this.close});
}

/// Tracks every ESP32 camera discovered on the network.
class Esp32CamerasModel extends Model {
  /// Every camera seen since the dashboard started, keyed by its ID.
  ///
  /// Offline cameras are kept so a saved view layout does not lose a tile when a
  /// battery-powered camera is switched off.
  final Map<String, Esp32Camera> cameras = {};

  StreamSubscription<Esp32CameraBeacon>? _beaconSubscription;
  Timer? _expiryTimer;

  /// The rover's camera views, mapped to the ESP32 camera IDs feeding them.
  ///
  /// This is what the cameras page edits, and it is saved so a view keeps its
  /// camera across restarts, IP changes, and cameras being unplugged.
  final Map<CameraName, String> bindings = {};

  /// How each camera's feed should be drawn, keyed by camera ID.
  ///
  /// This is display only: a camera that is mounted upside down or sideways is
  /// turned, and a soft picture is sharpened, all in the dashboard, so nothing
  /// about the feed itself has to change.
  final Map<String, Esp32CameraDisplay> displays = {};

  /// How the feed of [cameraId] should be drawn, or [Esp32CameraDisplay.none]
  /// if the user has not changed it.
  Esp32CameraDisplay displayFor(String? cameraId) =>
      displays[cameraId] ?? Esp32CameraDisplay.none;

  /// Changes how [cameraId]'s feed is drawn, and saves the choice so it survives
  /// a restart.
  Future<void> setDisplay(String cameraId, Esp32CameraDisplay display) async {
    if (display.isNone) {
      displays.remove(cameraId);
    } else {
      displays[cameraId] = display;
    }
    notifyListeners();
    await services.files.writeCameraDisplays(displays);
  }

  /// The rover view [cameraId] is mapped to, if any.
  CameraName? viewOf(String cameraId) {
    for (final entry in bindings.entries) {
      if (entry.value == cameraId) return entry.key;
    }
    return null;
  }

  /// The camera feeding a rover view, once that camera has been discovered.
  Esp32Camera? cameraFor(CameraName name) {
    final id = bindings[name];
    return id == null ? null : cameras[id];
  }

  /// Every camera, sorted by name.
  List<Esp32Camera> get allCameras =>
      cameras.values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// How many cameras are currently broadcasting.
  int get onlineCameraCount => cameras.values.where((camera) => camera.isOnline).length;

  /// Whether the discovery socket is listening.
  bool get isListening => services.cameras.isListening;

  /// Why discovery is not working, or null if it is.
  String? get discoveryError => services.cameras.error;

  @override
  Future<void> init() async {
    _beaconSubscription = services.cameras.beacons.listen(handleBeacon);
    _expiryTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => expireStaleCameras(),
    );
    await _readBindings();
    displays.addAll(await services.files.readCameraDisplays());
    _syncFeeds();
    notifyListeners();
  }

  /// Maps [camera] to a rover view, replacing whatever that view and camera
  /// were mapped to before. Pass a null [view] to unmap the camera.
  Future<void> assign(Esp32Camera camera, CameraName? view) async {
    bindings.removeWhere((name, id) => id == camera.id || name == view);
    if (view != null) {
      bindings[view] = camera.id;
    }
    _syncFeeds();
    notifyListeners();
    await services.files.writeCameraBindings({
      for (final entry in bindings.entries) entry.key.name: entry.value,
    });
  }

  /// Loads saved mappings, dropping any that this build no longer understands.
  Future<void> _readBindings() async {
    final saved = await services.files.readCameraBindings();
    bindings.clear();
    for (final entry in saved.entries) {
      final name = _cameraNameNamed(entry.key);
      if (name == null || entry.value.isEmpty) continue;
      bindings[name] = entry.value;
    }
  }

  /// Looks up a [CameraName] by its protocol buffer name.
  CameraName? _cameraNameNamed(String name) {
    for (final value in CameraName.values) {
      if (value.name == name) return value;
    }
    return null;
  }

  /// Points every rover camera view at its mapped ESP32 camera, if it has one.
  void _syncFeeds() {
    for (final name in CameraName.values) {
      if (name == CameraName.CAMERA_NAME_UNDEFINED) continue;
      final camera = cameraFor(name);
      models.video.setExternalFeed(
        name,
        cameraId: camera?.id,
        title: camera?.name,
        frames: camera?.frame,
        online: camera?.isOnline ?? false,
      );
    }
  }

  /// Adds a camera the first time it is seen, then updates it.
  void handleBeacon(Esp32CameraBeacon beacon) {
    final camera = cameras.putIfAbsent(beacon.id, () => Esp32Camera(beacon));
    camera.update(beacon);
    // A camera may appear after the view it feeds was mapped, or come back on a
    // new address, so re-check the mappings whenever the camera list changes.
    _syncFeeds();
    notifyListeners();
  }

  /// Marks cameras offline once their beacons stop.
  void expireStaleCameras() {
    final now = DateTime.now();
    var changed = false;
    for (final camera in cameras.values) {
      if (camera.isOnline && now.difference(camera.lastSeen) > esp32CameraTimeout) {
        camera.markOffline();
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    unawaited(_beaconSubscription?.cancel());
    _expiryTimer?.cancel();
    for (final camera in cameras.values) {
      camera.dispose();
    }
    cameras.clear();
    super.dispose();
  }
}
