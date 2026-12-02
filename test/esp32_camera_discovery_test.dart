import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/services.dart";

void main() {
  test("discovery service turns a UDP beacon into a camera", () async {
    // Port 0 lets the operating system pick a free port, so the test can run
    // while the dashboard is using the real discovery port.
    final service = Esp32CameraDiscoveryService(port: 0);
    addTearDown(service.dispose);
    await service.init();

    expect(service.error, isNull);
    expect(service.isListening, isTrue);

    final beaconFuture = service.beacons.first.timeout(const Duration(seconds: 5));
    final sender = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(sender.close);

    sender.send(
      utf8.encode(
        '{"proto":"burt-cam","v":1,"id":"a4cf12b3e8d0","name":"ESP32 cam 1BDC",'
        '"ip":"192.168.100.207","port":80,"fw":"1.2.0","res":"640x480",'
        '"framesize":10,"quality":12,"fps":9}',
      ),
      InternetAddress.loopbackIPv4,
      service.port,
    );

    final beacon = await beaconFuture;
    expect(beacon.id, "a4cf12b3e8d0");
    expect(beacon.ip, "192.168.100.207");
    expect(beacon.frameSize, 10);
  });

  test("discovery service ignores unrelated UDP traffic", () async {
    final service = Esp32CameraDiscoveryService(port: 0);
    addTearDown(service.dispose);
    await service.init();

    final received = <Esp32CameraBeacon>[];
    final subscription = service.beacons.listen(received.add);
    addTearDown(subscription.cancel);

    final sender = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(sender.close);
    sender.send(
      utf8.encode('{"hello":"world"}'),
      InternetAddress.loopbackIPv4,
      service.port,
    );

    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(received, isEmpty);
  });
}
