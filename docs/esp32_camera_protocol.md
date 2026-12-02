# ESP32 camera protocol

Lets the dashboard find ESP32 camera boards on its own network and control them,
without anyone typing IP addresses or editing the dashboard source.

Everything is plain HTTP except discovery, which is a UDP broadcast. A camera is
identified by its MAC address, so it keeps the same identity across reboots and
IP changes.

## Board builds

The sketch picks its camera pin map from the board definition, so each board gets
its own build:

| Board | FQBN |
|---|---|
| Seeed XIAO ESP32S3 Sense | `esp32:esp32:XIAO_ESP32S3:PSRAM=opi,PartitionScheme=max_app_8MB` |
| AI Thinker ESP32-CAM | `pio run -e esp32cam -t upload` (see below) |
| Seeed XIAO ESP32S3 Sense (PlatformIO) | `pio run -e xiao_s3 -t upload` |
| Waveshare ESP32-S3-ETH (PlatformIO) | `pio run -e waveshare_s3 -t upload` |
| Waveshare ESP32-S3-ETH | `esp32:esp32:esp32s3:FlashSize=16M,PSRAM=opi,PartitionScheme=app3M_fat9M_16MB,CDCOnBoot=cdc` with `--build-property compiler.cpp.extra_flags=-DCAM_PROFILE_WAVESHARE_ETH` |
| ESP32-S3-EYE / Freenove WROVER | `esp32:esp32:esp32s3:...` with `--build-property compiler.cpp.extra_flags=-DCAM_PROFILE_ESP32S3_FREENOVE` |
| generic ESP32-S3, no camera map | `esp32:esp32:esp32s3:FlashSize=16M,PSRAM=opi,PartitionScheme=app3M_fat9M_16MB,CDCOnBoot=cdc` |

The AI Thinker ESP32-CAM is built through PlatformIO rather than the Arduino
IDE, because it has to use the camera driver vendored in
`libraries/esp32-camera`. This board's OV3660 sometimes withholds an ACK from a
register write while its auto-white-balance engine is busy; the stock driver
aborts the whole sensor initialisation on the first miss and the board then
reports `camera: false` until it is power cycled. The vendored copy retries each
SCCB transaction, so the sensor comes up every time. `firmware/esp32cam/platformio.ini`
holds that build; flashing it with the Arduino IDE instead uses the framework's
prebuilt driver and reproduces the failure.

Once the board is running, `capture` on the USB serial console grabs a frame and
prints its size, which is the quickest way to confirm the sensor works when the
board is on a network you cannot reach from your computer.

The Waveshare ESP32-S3-ETH build is wired only. It drives the board's W5500
over SPI, takes an address over DHCP and never starts WiFi, so it has no access
point and no SSID to configure: plug the cable into a network with a DHCP server
and the camera shows up in discovery like any other. Without a cable it has no
address and stops broadcasting.

A generic ESP32-S3 has no camera pins compiled in. It still serves `/status` and
broadcasts discovery beacons, but reports `"camera": false`; add its pin map to
the sketch to give it video. `CDCOnBoot=cdc` is required on native-USB S3 boards,
otherwise `Serial` goes to UART0 and the serial commands are unreachable.

## Discovery

A camera broadcasts a UDP datagram to port **43211** every **2 seconds**, on the
network it is connected to. If a WiFi camera is only running its own access point
(no network joined), it broadcasts on that access point instead, so a laptop
joined to `RoverCam` can still find it. A wired camera broadcasts on its Ethernet
interface, from the address DHCP gave it.

The payload is a single JSON object, UTF-8, no trailing null:

```json
{
  "proto": "burt-cam",
  "v": 1,
  "id": "a4cf12b3e8d0",
  "name": "ESP32 cam 1BDC",
  "ip": "192.168.100.207",
  "port": 80,
  "streamPort": 81,
  "fw": "1.3.1",
  "res": "640x480",
  "framesize": 10,
  "quality": 12,
  "fps": 9
}
```

| Field | Meaning |
|---|---|
| `proto` | Always `burt-cam`. Anything else is ignored. |
| `v` | Protocol version. The dashboard only accepts `1`. |
| `id` | MAC address with separators removed. Unique key for the camera. |
| `name` | Human name, default `ESP32 cam <last 4 of MAC>`. |
| `ip` | Address the camera can be reached at right now. |
| `port` | HTTP port for status and control, currently always `80`. |
| `streamPort` | Port for the MJPEG stream, currently always `81`. Firmware before 1.3.0 has no such field and streams from `port`. |
| `fw` | Firmware version. |
| `res` | Resolution label, e.g. `640x480`. |
| `framesize` | Sensor frame size index, for the control API. |
| `quality` | JPEG quality, 5 (best) to 63 (smallest). |
| `fps` | Frames per second the camera is producing. |

The dashboard treats a camera as offline after **8 seconds** without a beacon
(four missed broadcasts). It keeps showing the camera, greyed out, so an
unplugged board does not silently disappear from a saved view layout.

## Control

```
GET http://<ip>:<port>/control?var=<variable>&val=<value>
```

| Variable | Values | Effect |
|---|---|---|
| `framesize` | one of the values in `/status`'s `sizes` | Sensor resolution |
| `quality` | 5–63 | JPEG quality |
| `vflip` | 0 or 1 | Vertical flip, saved on the camera |
| `hmirror` | 0 or 1 | Horizontal flip, saved on the camera |
| `name` | up to 32 characters, URL-encoded | Renames the camera |

A successful request answers `{"ok":true,"var":"quality","val":12}`. An invalid
value answers HTTP 400 with a plain-text reason and changes nothing.

Changing `framesize` or `quality` restarts the camera sensor, which drops open
streams for about a second. The dashboard reconnects automatically.

## Status

```
GET http://<ip>:<port>/status
```

Returns the camera's current state plus the frame sizes it supports:

```json
{
  "proto": "burt-cam",
  "v": 1,
  "id": "a4cf12b3e8d0",
  "name": "ESP32 cam 1BDC",
  "fw": "1.3.1",
  "port": 80,
  "streamPort": 81,
  "camera": true,
  "error": 0,
  "framesize": 10,
  "resolution": "640x480",
  "quality": 12,
  "fps": 9,
  "sizes": [[5, "240x240"], [8, "400x296"], [9, "480x320"], [10, "640x480"], [11, "800x600"]],
  "vflip": 0,
  "hmirror": 1,
  "ap": "RoverCam-AF24",
  "sta": "HT-HD01-1BDC",
  "ip": "192.168.100.207"
}
```

`sizes` is the only way to know what a board's sensor supports, since it differs
between OV2640 and OV3660 modules.

## Video

```
GET http://<ip>:<streamPort>/stream
```

A standard `multipart/x-mixed-replace` MJPEG stream, one JPEG per part. The
dashboard reads the raw stream and splits frames on the JPEG start and end
markers, so it does not depend on the boundary string.

The stream is served on its own port (`81`) by a second HTTP server. A stream
handler holds its server's task for as long as the viewer stays connected, so
sharing the port with the API would make `/status`, `/capture` and `/control`
hang until the viewer disconnected. `GET http://<ip>:80/stream` answers a `302`
redirect to the stream port, so older clients and browser bookmarks still work.

```
GET http://<ip>:<port>/capture
```

A single JPEG snapshot. This answers in a few hundred milliseconds even while a
stream is open, because it is served by the API server rather than the stream
server.
