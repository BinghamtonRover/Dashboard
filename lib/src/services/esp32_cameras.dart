import "dart:async";
import "dart:io";

import "package:flutter/foundation.dart";

import "package:rover_dashboard/data.dart";

import "service.dart";

/// Listens for ESP32 cameras announcing themselves on the local network.
///
/// Cameras broadcast a JSON beacon to [esp32CameraPort] every couple of
/// seconds. This service just turns those datagrams into
/// [Esp32CameraBeacon]s; deciding which cameras exist and when they go offline
/// is the job of `Esp32CamerasModel`.
class Esp32CameraDiscoveryService extends Service {
  /// Creates a discovery service listening on [port].
  ///
  /// Pass 0 to let the operating system choose a free port; [port] then reports
  /// the port it picked. Tests do this so they can run while the dashboard is
  /// using [esp32CameraPort].
  Esp32CameraDiscoveryService({int port = esp32CameraPort})
    : _requestedPort = port;

  final int _requestedPort;
  int? _boundPort;

  /// The UDP port beacons are broadcast to.
  ///
  /// Before [init] this is the requested port; afterwards it is the port the
  /// socket actually bound to.
  int get port => _boundPort ?? _requestedPort;

  RawDatagramSocket? _socket;
  final StreamController<Esp32CameraBeacon> _beacons =
      StreamController<Esp32CameraBeacon>.broadcast();

  /// Every valid beacon received from a camera.
  Stream<Esp32CameraBeacon> get beacons => _beacons.stream;

  /// Whether the discovery socket is bound and listening.
  bool get isListening => _socket != null;

  /// Why discovery is not working, or null if it is.
  String? error;

  @override
  Future<void> init() async {
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
      );
      socket.broadcastEnabled = true;
      socket.listen((event) {
        if (event != RawSocketEvent.read) {
          return;
        }
        final datagram = socket.receive();
        if (datagram == null) {
          return;
        }
        final beacon = Esp32CameraBeacon.tryParse(datagram.data);
        if (beacon != null) {
          _beacons.add(beacon);
        }
      });
      _socket = socket;
      _boundPort = socket.port;
      error = null;
    } catch (exception) {
      // Another program may already hold the port. The dashboard keeps working,
      // just without ESP32 cameras, so this must not stop startup.
      error = "Could not listen for ESP32 cameras on UDP $port: $exception";
      if (kDebugMode) {
        debugPrint(error);
      }
    }
  }

  @override
  Future<void> dispose() async {
    _socket?.close();
    _socket = null;
    _boundPort = null;
    await _beacons.close();
  }
}
