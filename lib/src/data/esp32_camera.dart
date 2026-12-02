import "dart:convert";
import "dart:math" as math;
import "dart:typed_data";

import "package:burt_network/protobuf.dart";

/// The UDP port ESP32 cameras broadcast their discovery beacons on.
///
/// See `docs/esp32_camera_protocol.md` for the full protocol.
const int esp32CameraPort = 43211;

/// The protocol name written in every discovery beacon.
const String esp32CameraProtocol = "burt-cam";

/// The discovery protocol version this dashboard understands.
const int esp32CameraVersion = 1;

/// How long a camera can go without a beacon before it is considered offline.
const Duration esp32CameraTimeout = Duration(seconds: 8);

/// How the dashboard presents a camera's frames.
///
/// A feed can be mirrored on either axis, rotated in quarter turns, and
/// sharpened at its own size. This only changes what the dashboard draws: the
/// frames the camera sends are untouched, so the camera's own web page and
/// saved screenshots keep the sensor's view.
class Esp32CameraDisplay {
  /// Creates a display setup.
  const Esp32CameraDisplay({
    this.mirrorHorizontal = false,
    this.mirrorVertical = false,
    this.quarterTurns = 0,
    this.nativeAa = false,
  });

  /// Parses saved display settings, falling back to [none] if they are
  /// malformed.
  factory Esp32CameraDisplay.fromJson(Json json) {
    final turns = json["quarterTurns"];
    return Esp32CameraDisplay(
      mirrorHorizontal: json["mirrorHorizontal"] == true,
      mirrorVertical: json["mirrorVertical"] == true,
      quarterTurns: turns is int && turns > 0 ? turns % 4 : 0,
      nativeAa: json["nativeAa"] == true,
    );
  }

  /// The sensor's own view: nothing mirrored, rotated or sharpened.
  static const Esp32CameraDisplay none = Esp32CameraDisplay();

  /// Whether frames are flipped left to right.
  final bool mirrorHorizontal;

  /// Whether frames are flipped top to bottom.
  final bool mirrorVertical;

  /// How far the feed is turned clockwise, in quarter turns from 0 to 3.
  final int quarterTurns;

  /// Whether frames are sharpened at their own size with RCAS.
  ///
  /// The frame is drawn at the size the camera sends it, so nothing is
  /// enlarged; only the detail already in the picture is brought out.
  final bool nativeAa;

  /// Whether the feed is drawn exactly as the camera sent it.
  bool get isNone =>
      !mirrorHorizontal &&
      !mirrorVertical &&
      !nativeAa &&
      quarterTurns % 4 == 0;

  /// Returns a copy of these settings with the given fields replaced.
  Esp32CameraDisplay copyWith({
    bool? mirrorHorizontal,
    bool? mirrorVertical,
    int? quarterTurns,
    bool? nativeAa,
  }) => Esp32CameraDisplay(
    mirrorHorizontal: mirrorHorizontal ?? this.mirrorHorizontal,
    mirrorVertical: mirrorVertical ?? this.mirrorVertical,
    quarterTurns: (quarterTurns ?? this.quarterTurns) % 4,
    nativeAa: nativeAa ?? this.nativeAa,
  );

  /// These settings turned one more quarter turn clockwise.
  Esp32CameraDisplay get rotated =>
      copyWith(quarterTurns: (quarterTurns + 1) % 4);

  /// Converts these settings to JSON for saving.
  Json toJson() => {
    "mirrorHorizontal": mirrorHorizontal,
    "mirrorVertical": mirrorVertical,
    "quarterTurns": quarterTurns,
    "nativeAa": nativeAa,
  };

  @override
  bool operator ==(Object other) =>
      other is Esp32CameraDisplay &&
      other.mirrorHorizontal == mirrorHorizontal &&
      other.mirrorVertical == mirrorVertical &&
      other.quarterTurns == quarterTurns &&
      other.nativeAa == nativeAa;

  @override
  int get hashCode =>
      Object.hash(mirrorHorizontal, mirrorVertical, quarterTurns, nativeAa);
}

/// A control a camera accepts over `GET /control?var=<key>&val=<value>`.
enum Esp32CameraControl {
  /// Changes the sensor frame size. Values come from [Esp32CameraStatus.sizes],
  /// since supported sizes depend on the sensor.
  frameSize("framesize"),

  /// Changes the JPEG quality, from 5 (best and largest) to 63 (smallest).
  quality("quality");

  /// Creates a control with the name the firmware expects.
  const Esp32CameraControl(this.key);

  /// The query parameter name used by the camera firmware.
  final String key;
}

/// One discovery beacon, broadcast by an ESP32 camera every couple of seconds.
///
/// The beacon is the only thing the dashboard needs to find a camera: it says
/// who the camera is, where it is, and what it is currently doing.
class Esp32CameraBeacon {
  /// Creates a beacon.
  const Esp32CameraBeacon({
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
    required this.streamPort,
    required this.firmware,
    required this.resolution,
    required this.frameSize,
    required this.quality,
    required this.framesPerSecond,
    required this.receivedAt,
  });

  /// Parses a beacon, throwing a [FormatException] if it is not valid.
  factory Esp32CameraBeacon.fromJson(Json json, {DateTime? receivedAt}) {
    if (json["proto"] != esp32CameraProtocol) {
      throw const FormatException("Not an ESP32 camera beacon");
    }
    if (json["v"] != esp32CameraVersion) {
      throw FormatException("Unsupported ESP32 camera protocol: ${json["v"]}");
    }
    final id = json["id"];
    final ip = json["ip"];
    if (id is! String || id.isEmpty) {
      throw const FormatException("ESP32 camera beacon has no id");
    }
    if (ip is! String || ip.isEmpty) {
      throw const FormatException("ESP32 camera beacon has no address");
    }
    final port = _int(json, "port", fallback: 80);
    return Esp32CameraBeacon(
      id: id,
      name: _string(json, "name", fallback: id),
      ip: ip,
      port: port,
      // Firmware before 1.3.0 served the stream from the main port.
      streamPort: _int(json, "streamPort", fallback: port),
      firmware: _string(json, "fw", fallback: "unknown"),
      resolution: _string(json, "res", fallback: "unknown"),
      frameSize: _int(json, "framesize"),
      quality: _int(json, "quality"),
      framesPerSecond: _int(json, "fps", fallback: 0),
      receivedAt: receivedAt ?? DateTime.now(),
    );
  }

  /// The MAC address with separators removed, used as the camera's identity.
  final String id;

  /// The name the camera reports, set on the camera or defaulted from its MAC.
  final String name;

  /// The address the camera is reachable at.
  final String ip;

  /// The HTTP port the camera is listening on.
  final int port;

  /// The port the camera serves its MJPEG stream on.
  ///
  /// This is separate from [port] because a stream occupies the camera's HTTP
  /// server for as long as it runs, which would block status and control
  /// requests sharing that server.
  final int streamPort;

  /// The camera's firmware version.
  final String firmware;

  /// The current resolution, as a label like `640x480`.
  final String resolution;

  /// The current sensor frame size index.
  final int frameSize;

  /// The current JPEG quality.
  final int quality;

  /// The frames per second the camera reported.
  final int framesPerSecond;

  /// When the dashboard received this beacon.
  final DateTime receivedAt;

  /// The address of the camera's status endpoint.
  Uri get statusUri => Uri.parse("http://$ip:$port/status");

  /// The address of the camera's MJPEG stream.
  Uri get streamUri => Uri.parse("http://$ip:$streamPort/stream");

  /// The address of the camera's control endpoint.
  Uri get controlUri => Uri.parse("http://$ip:$port/control");

  /// Builds the address used to change one control on the camera.
  Uri controlUriFor(Esp32CameraControl control, int value) =>
      controlUri.replace(queryParameters: {"var": control.key, "val": "$value"});

  /// Returns a copy of this beacon with the given fields replaced.
  Esp32CameraBeacon copyWith({
    String? name,
    int? frameSize,
    int? quality,
    int? framesPerSecond,
    String? resolution,
    DateTime? receivedAt,
  }) => Esp32CameraBeacon(
    id: id,
    name: name ?? this.name,
    ip: ip,
    port: port,
    streamPort: streamPort,
    firmware: firmware,
    resolution: resolution ?? this.resolution,
    frameSize: frameSize ?? this.frameSize,
    quality: quality ?? this.quality,
    framesPerSecond: framesPerSecond ?? this.framesPerSecond,
    receivedAt: receivedAt ?? this.receivedAt,
  );

  /// Parses a raw beacon datagram, returning null if it is not one.
  static Esp32CameraBeacon? tryParse(List<int> datagram, {DateTime? receivedAt}) {
    try {
      final decoded = jsonDecode(utf8.decode(datagram));
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      return Esp32CameraBeacon.fromJson(decoded, receivedAt: receivedAt);
    } on FormatException {
      return null;
    }
  }

  static int _int(Json json, String key, {int? fallback}) {
    final value = json[key];
    if (value is int) {
      return value;
    }
    if (fallback != null) {
      return fallback;
    }
    throw FormatException("ESP32 camera beacon is missing '$key'");
  }

  static String _string(Json json, String key, {required String fallback}) {
    final value = json[key];
    return value is String && value.isNotEmpty ? value : fallback;
  }
}

/// One resolution a camera supports.
class Esp32CameraSize {
  /// Creates a resolution option.
  const Esp32CameraSize({required this.value, required this.label});

  /// Parses `[value, label]` as returned by a camera's `/status` endpoint.
  factory Esp32CameraSize.fromJson(List<dynamic> json) => Esp32CameraSize(
    value: json[0] as int,
    label: json[1] as String,
  );

  /// The frame size index the camera expects.
  final int value;

  /// A human label, like `640x480`.
  final String label;
}

/// The full state of a camera, as reported by `GET /status`.
class Esp32CameraStatus {
  /// Creates a status.
  const Esp32CameraStatus({
    required this.cameraReady,
    required this.resolution,
    required this.frameSize,
    required this.quality,
    required this.framesPerSecond,
    required this.sizes,
  });

  /// Parses a `/status` response, returning null if it is malformed.
  static Esp32CameraStatus? fromJson(Json json) {
    final frameSize = json["framesize"];
    if (frameSize is! int) {
      return null;
    }
    final sizes = <Esp32CameraSize>[];
    final rawSizes = json["sizes"];
    if (rawSizes is List) {
      for (final entry in rawSizes) {
        if (entry is List && entry.length >= 2 && entry[0] is int && entry[1] is String) {
          sizes.add(Esp32CameraSize.fromJson(entry));
        }
      }
    }
    return Esp32CameraStatus(
      cameraReady: json["camera"] == true,
      resolution: json["resolution"] is String ? json["resolution"] as String : "unknown",
      frameSize: frameSize,
      quality: json["quality"] is int ? json["quality"] as int : 12,
      framesPerSecond: json["fps"] is int ? json["fps"] as int : 0,
      sizes: sizes,
    );
  }

  /// Whether the camera sensor is working.
  final bool cameraReady;

  /// The current resolution label.
  final String resolution;

  /// The current frame size index.
  final int frameSize;

  /// The current JPEG quality.
  final int quality;

  /// The frames per second the camera is producing.
  final int framesPerSecond;

  /// Every frame size the camera accepts, in the order the firmware offers them.
  final List<Esp32CameraSize> sizes;
}

/// Splits a `multipart/x-mixed-replace` MJPEG stream into JPEG frames.
///
/// Frames are found by their start and end markers rather than by the multipart
/// boundary, so this works with any camera that emits standard JPEGs, even if it
/// splits a frame across several network chunks.
///
/// Every byte is scanned once, however many chunks it arrives in, and the stream
/// is held in a [Uint8List] rather than a boxed list of ints. The previous
/// version rescanned the whole partial frame for its end marker each time a
/// chunk arrived, which made a large frame quadratic in the number of chunks.
class MjpegFrameParser {
  /// The largest amount of unparsed data to hold before giving up on a frame.
  static const int maxBufferedBytes = 4 * 1024 * 1024;

  /// How much room to make for the first frame.
  static const int _initialCapacity = 32 * 1024;

  Uint8List _buffer = Uint8List(0);
  int _length = 0;

  /// Where the frame still being received starts, or -1 while looking for one.
  int _start = -1;

  /// The next byte to look at, so bytes already searched are never searched again.
  int _scan = 0;

  /// Adds a chunk of the stream and returns every frame it completed.
  List<Uint8List> add(List<int> chunk) {
    _append(chunk);
    final frames = <Uint8List>[];

    while (true) {
      if (_start < 0) {
        final start = _findMarker(0xD8, _scan);
        if (start < 0) {
          // Its marker may be split across chunks, so keep the last byte.
          _scan = _length > 0 ? _length - 1 : 0;
          break;
        }
        _start = start;
        _scan = start + 2;
      }

      final end = _findMarker(0xD9, _scan);
      if (end < 0) {
        // Keep the last byte for the same reason, but never look at the start
        // marker itself again.
        _scan = math.max(_start + 2, _length - 1);
        break;
      }

      frames.add(_buffer.sublist(_start, end + 2));
      _start = -1;
      _scan = end + 2;
    }

    // While a frame is incomplete, its start and the bytes before it have to
    // stay. Once nothing is pending, everything already searched can be dropped.
    if (_start < 0) {
      _compact(_scan);
    }
    if (_length > maxBufferedBytes) {
      // A start marker that never ends would grow forever. Drop the stream so
      // the camera's next frame starts over.
      reset();
    }
    return frames;
  }

  /// Clears any partial frame, for example before reconnecting.
  void reset() {
    _buffer = Uint8List(0);
    _length = 0;
    _start = -1;
    _scan = 0;
  }

  /// Copies [chunk] onto the end of the buffer, growing it as needed.
  void _append(List<int> chunk) {
    final needed = _length + chunk.length;
    if (needed > _buffer.length) {
      var capacity = _buffer.isEmpty ? _initialCapacity : _buffer.length * 2;
      while (capacity < needed) {
        capacity *= 2;
      }
      _buffer = Uint8List(capacity)..setRange(0, _length, _buffer);
    }
    _buffer.setRange(_length, needed, chunk);
    _length = needed;
  }

  /// Drops everything before [from], which has already been searched or used.
  void _compact(int from) {
    if (from <= 0) {
      return;
    }
    final remaining = _length - from;
    if (remaining > 0) {
      _buffer.setRange(0, remaining, _buffer, from);
    }
    _length = remaining;
    _scan = 0;
  }

  /// Finds `FF <marker>` at or after [from].
  int _findMarker(int marker, int from) {
    final buffer = _buffer;
    final last = _length - 1;
    for (var i = from < 0 ? 0 : from; i < last; i++) {
      if (buffer[i] == 0xFF && buffer[i + 1] == marker) {
        return i;
      }
    }
    return -1;
  }
}
