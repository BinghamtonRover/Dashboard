/*
 * Rover camera — MJPEG stream over WiFi, or over Ethernet on the Waveshare
 * ESP32-S3-ETH, for three board types.
 *
 *   Seeed XIAO ESP32S3 Sense   esp32:esp32:XIAO_ESP32S3
 *   AI Thinker ESP32-CAM       esp32:esp32:esp32cam
 *   generic ESP32-S3 + camera  esp32:esp32:esp32s3
 *
 * The pin map is chosen at compile time from the target chip, so each board gets
 * a build for its own wiring. Everything else — the HTTP server, the discovery
 * beacon, the serial commands — is identical on all of them.
 *
 * Serves a live MJPEG stream over the network:
 *
 *   http://<name>.local/        live view + resolution/quality controls
 *   http://<name>.local/stream  raw MJPEG stream
 *   http://<name>.local/capture single JPEG snapshot
 *   http://<name>.local/status  JSON status
 *   http://<name>.local/wifi    network setup
 *
 * The WiFi builds always raise their own access point, so they are reachable
 * even before joining a network:
 *
 *   SSID: RoverCam-XXXX   Password: rovercam123   Address: http://192.168.4.1
 *
 * XXXX is the last four digits of the board's MAC, so several cameras can sit
 * next to each other without their access points colliding.
 *
 * To put it on the rover network, open http://192.168.4.1/wifi and enter the
 * network name and password, or send the command below over USB serial:
 *
 *   wifi <network name> <password>
 *
 * Credentials are stored in NVS and survive reboots and firmware updates.
 * Holding BOOT at power-up clears them and returns to the access point.
 *
 * The Waveshare ESP32-S3-ETH build is wired only: it brings up the board's
 * W5500, takes an address over DHCP and never starts WiFi. There is no access
 * point, and the /wifi page has nothing to configure.
 */

#include <Arduino.h>
#if defined(CAM_USE_ETHERNET)
// The Waveshare board reaches the network through its W5500 over SPI, so this
// build drives the ESP-IDF Ethernet stack directly and never starts WiFi.
#include <SPI.h>
#include <WiFiUdp.h>
#include <driver/spi_master.h>
#include "esp_eth.h"
#include "esp_event.h"
#include "esp_netif.h"
#include "esp_netif_defaults.h"
#else
#include <WiFi.h>
#include <WiFiUdp.h>
#endif
#include <Preferences.h>
#include <ESPmDNS.h>
#include <esp_mac.h>
#include <esp_camera.h>
#include <esp_http_server.h>

// Camera wiring, one block per supported board.
//
// The board decides which map is compiled in. A generic ESP32-S3 without a
// known camera pin map still runs the server and the discovery beacon, it just
// reports no camera instead of crashing on pins that belong to something else.
//
// Build a generic ESP32-S3 with -DCAM_PROFILE_ESP32S3_FREENOVE when it uses the
// common ESP32-S3-EYE / Freenove WROVER camera wiring, or with
// -DCAM_PROFILE_WAVESHARE_ETH for the Waveshare ESP32-S3-ETH camera header.
#if defined(CAM_PROFILE_WAVESHARE_ETH)
#define BOARD_NAME "Waveshare ESP32-S3-ETH"
#define PWDN_GPIO_NUM  8
#define RESET_GPIO_NUM -1
#define XCLK_GPIO_NUM  3
#define SIOD_GPIO_NUM  48
#define SIOC_GPIO_NUM  47
#define Y9_GPIO_NUM    18
#define Y8_GPIO_NUM    15
#define Y7_GPIO_NUM    38
#define Y6_GPIO_NUM    40
#define Y5_GPIO_NUM    42
#define Y4_GPIO_NUM    46
#define Y3_GPIO_NUM    45
#define Y2_GPIO_NUM    41
#define VSYNC_GPIO_NUM 1
#define HREF_GPIO_NUM  2
#define PCLK_GPIO_NUM  39
#elif defined(CAM_PROFILE_ESP32S3_FREENOVE)
#define BOARD_NAME "ESP32-S3 (ESP32-S3-EYE pins)"
#define PWDN_GPIO_NUM  -1
#define RESET_GPIO_NUM -1
#define XCLK_GPIO_NUM  15
#define SIOD_GPIO_NUM  4
#define SIOC_GPIO_NUM  5
#define Y9_GPIO_NUM    16
#define Y8_GPIO_NUM    17
#define Y7_GPIO_NUM    18
#define Y6_GPIO_NUM    12
#define Y5_GPIO_NUM    10
#define Y4_GPIO_NUM    8
#define Y3_GPIO_NUM    9
#define Y2_GPIO_NUM    11
#define VSYNC_GPIO_NUM 6
#define HREF_GPIO_NUM  7
#define PCLK_GPIO_NUM  13
#elif defined(ARDUINO_XIAO_ESP32S3)
#define BOARD_NAME "XIAO ESP32S3 Sense"
#define PWDN_GPIO_NUM  -1
#define RESET_GPIO_NUM -1
#define XCLK_GPIO_NUM  10
#define SIOD_GPIO_NUM  40
#define SIOC_GPIO_NUM  39
#define Y9_GPIO_NUM    48
#define Y8_GPIO_NUM    11
#define Y7_GPIO_NUM    12
#define Y6_GPIO_NUM    14
#define Y5_GPIO_NUM    16
#define Y4_GPIO_NUM    18
#define Y3_GPIO_NUM    17
#define Y2_GPIO_NUM    15
#define VSYNC_GPIO_NUM 38
#define HREF_GPIO_NUM  47
#define PCLK_GPIO_NUM  13
#elif defined(CONFIG_IDF_TARGET_ESP32)
#define BOARD_NAME "AI Thinker ESP32-CAM"
#define PWDN_GPIO_NUM  32
#define RESET_GPIO_NUM -1
#define XCLK_GPIO_NUM  0
#define SIOD_GPIO_NUM  26
#define SIOC_GPIO_NUM  27
#define Y9_GPIO_NUM    35
#define Y8_GPIO_NUM    34
#define Y7_GPIO_NUM    39
#define Y6_GPIO_NUM    36
#define Y5_GPIO_NUM    21
#define Y4_GPIO_NUM    19
#define Y3_GPIO_NUM    18
#define Y2_GPIO_NUM    5
#define VSYNC_GPIO_NUM 25
#define HREF_GPIO_NUM  23
#define PCLK_GPIO_NUM  22
#elif defined(CONFIG_IDF_TARGET_ESP32S3)
#define BOARD_NAME "ESP32-S3 (no camera map)"
#define CAMERA_DISABLED 1
#else
#error "No camera pin map for this target"
#endif

namespace {

constexpr const char *kApPass = "rovercam123";
constexpr const char *kBoundary = "123456789000000000000987654321";

// Discovery protocol, shared with the dashboard. See docs/esp32_camera_protocol.md.
//
// Every camera broadcasts a small JSON beacon to kBeaconPort a few times a
// second so the dashboard can list them without being told any addresses.
constexpr const char *kProtocol = "burt-cam";
constexpr int kProtocolVersion = 1;
constexpr const char *kFirmwareVersion = "1.3.1";
constexpr uint16_t kHttpPort = 80;
// The MJPEG stream gets its own server: a stream handler occupies the HTTP
// server's task for as long as it runs, so on one port a live feed would block
// /status, /capture and /control until the viewer disconnected.
constexpr uint16_t kStreamPort = 81;
constexpr uint16_t kBeaconPort = 43211;
constexpr uint32_t kBeaconInterval = 2000;

// Frame sizes the UI offers, labelled with what the sensor really outputs.
//
// The OV3660 does not follow the standard framesize names: the driver maps the
// index through its own resolution table, so requesting SVGA returns 480x320.
// Sizes above 800x600 fail on this sensor and stall the camera permenently, so
// the list is limited to values verified on hardware.
struct FrameOption {
  int value;
  const char *label;
};

constexpr FrameOption kOv3660Sizes[] = {
  {5, "240x240"}, {8, "400x296"}, {9, "480x320"}, {10, "640x480"}, {11, "800x600"},
};
constexpr FrameOption kStandardSizes[] = {
  {5, "QVGA 320x240"}, {8, "VGA 640x480"}, {9, "SVGA 800x600"},
  {11, "HD 1280x720"}, {13, "UXGA 1600x1200"},
};

const FrameOption *frameOptions = kStandardSizes;
int frameOptionCount = sizeof(kStandardSizes) / sizeof(kStandardSizes[0]);

Preferences prefs;
httpd_handle_t server = nullptr;
httpd_handle_t streamServer = nullptr;
bool cameraReady = false;
esp_err_t cameraError = ESP_OK;

// A camera that is missing or seated badly at boot is worth retrying: the
// sensor can be reconnected without power cycling the board.
const uint32_t kCameraRetryMs = 10000;
uint32_t nextCameraRetryAt = 0;
#ifndef CAMERA_DISABLED
bool cameraRetryLogged = false;
#endif

// The OV3660 degrades badly if its frame size is changed while streaming, so a
// size or quality change restarts the camera once the current viewers drop off.
int sensorPid = 0;
// Streams and in-flight snapshots using the sensor; a settings restart waits
// for this to reach zero.
volatile int activeStreams = 0;
volatile int streamGeneration = 0;
volatile bool pendingRestart = false;
volatile bool cameraRebooting = false;

// Protects the stream count and the restart flags: a new stream must not start
// while the camera is being re-initialised, and a restart must not begin while
// a stream is using the sensor.
portMUX_TYPE streamStateMux = portMUX_INITIALIZER_UNLOCKED;

String staSsid;
String staPass;
uint32_t staRetryAt = 0;

// ---------------------------------------------------------------------------
// Networking
//
// WiFi builds raise an access point and optionally join a network. The Ethernet
// build talks to the on-board W5500 over SPI and never enables WiFi, so the
// cable is the only path to the camera.
// ---------------------------------------------------------------------------
#if defined(CAM_USE_ETHERNET)
// W5500 wiring on the Waveshare ESP32-S3-ETH.
constexpr int kEthSckPin = 13;
constexpr int kEthMisoPin = 12;
constexpr int kEthMosiPin = 11;
constexpr int kEthCsPin = 14;
constexpr int kEthIntPin = 10;
constexpr int kEthRstPin = 9;

esp_netif_t *ethNetif = nullptr;
esp_eth_handle_t ethHandle = nullptr;
esp_eth_mac_t *ethMac = nullptr;
esp_eth_phy_t *ethPhy = nullptr;
esp_eth_netif_glue_handle_t ethGlue = nullptr;
bool ethLinkUp = false;
// Set by the event task when the link drops; loop() rebinds mDNS so a new DHCP
// lease is announced under the same name.
volatile bool mdnsReset = false;

void onEthernetEvent(void *, esp_event_base_t base, int32_t id, void *) {
  if (base != ETH_EVENT) return;
  if (id == ETHERNET_EVENT_CONNECTED) {
    ethLinkUp = true;
    Serial.println("ethernet: link up");
  } else if (id == ETHERNET_EVENT_DISCONNECTED) {
    ethLinkUp = false;
    mdnsReset = true;
    Serial.println("ethernet: link down");
  }
}

// Brings up the W5500 and the lwIP interface behind it. The DHCP client starts
// when the link comes up, so this can return before the board has an address.
bool ethernetStart() {
  if (ethHandle) return true;

  esp_err_t err = esp_netif_init();
  if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) return false;
  // Arduino only creates the default event loop when WiFi starts, which this
  // build never does, and the Ethernet driver reports link changes through it.
  err = esp_event_loop_create_default();
  if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) return false;
  esp_event_handler_register(ETH_EVENT, ESP_EVENT_ANY_ID, onEthernetEvent, nullptr);

  spi_bus_config_t bus = {};
  bus.mosi_io_num = kEthMosiPin;
  bus.miso_io_num = kEthMisoPin;
  bus.sclk_io_num = kEthSckPin;
  bus.quadwp_io_num = -1;
  bus.quadhd_io_num = -1;
  if (spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO) != ESP_OK) {
    Serial.println("ethernet: spi bus failed");
    return false;
  }

  // The W5500 frame is a 16-bit address in the command phase followed by an
  // 8-bit control byte in the address phase, then the data. Leaving these at
  // zero drops the whole address/control prefix and every register access lands
  // in the wrong place.
  spi_device_interface_config_t device = {};
  device.command_bits = 16;
  device.address_bits = 8;
  device.mode = 0;
  device.clock_speed_hz = 20 * 1000 * 1000;
  device.input_delay_ns = 20;
  device.spics_io_num = kEthCsPin;
  device.queue_size = 20;
  spi_device_handle_t spiDevice = nullptr;
  if (spi_bus_add_device(SPI2_HOST, &device, &spiDevice) != ESP_OK) {
    Serial.println("ethernet: spi device failed");
    return false;
  }

  // The SPI Ethernet driver is interrupt driven, so the shared GPIO ISR service
  // has to exist before the driver installs its handler.
  esp_err_t isr = gpio_install_isr_service(0);
  if (isr != ESP_OK && isr != ESP_ERR_INVALID_STATE) {
    Serial.println("ethernet: gpio isr service failed");
    return false;
  }

  eth_w5500_config_t w5500 = ETH_W5500_DEFAULT_CONFIG(spiDevice);
  w5500.int_gpio_num = kEthIntPin;
  eth_mac_config_t macConfig = ETH_MAC_DEFAULT_CONFIG();
  ethMac = esp_eth_mac_new_w5500(&w5500, &macConfig);

  eth_phy_config_t phyConfig = ETH_PHY_DEFAULT_CONFIG();
  phyConfig.phy_addr = 1;
  phyConfig.reset_gpio_num = kEthRstPin;
  ethPhy = esp_eth_phy_new_w5500(&phyConfig);
  if (ethMac == nullptr || ethPhy == nullptr) {
    Serial.println("ethernet: driver create failed");
    return false;
  }

  esp_eth_config_t driverConfig = ETH_DEFAULT_CONFIG(ethMac, ethPhy);
  if (esp_eth_driver_install(&driverConfig, &ethHandle) != ESP_OK) {
    Serial.println("ethernet: driver install failed");
    return false;
  }

  // The W5500 needs its own address: the eFuse MAC belongs to the WiFi
  // interface, and both could end up on the same network.
  uint8_t mac[6] = {0};
  esp_read_mac(mac, ESP_MAC_WIFI_STA);
  mac[5] ^= 0x02;
  esp_eth_ioctl(ethHandle, ETH_CMD_S_MAC_ADDR, mac);

  esp_netif_config_t netifConfig = ESP_NETIF_DEFAULT_ETH();
  ethNetif = esp_netif_new(&netifConfig);
  if (ethNetif == nullptr) {
    Serial.println("ethernet: netif create failed");
    return false;
  }
  ethGlue = esp_eth_new_netif_glue(ethHandle);
  esp_netif_attach(ethNetif, ethGlue);
  if (esp_eth_start(ethHandle) != ESP_OK) {
    Serial.println("ethernet: driver start failed");
    return false;
  }
  Serial.println("ethernet: W5500 started, waiting for DHCP");
  return true;
}
#endif

// True once the camera has an address it can be reached at.
bool networkConnected() {
#if defined(CAM_USE_ETHERNET)
  // A lease can outlive the cable, so the link state matters as much as the
  // address: without it the camera would keep advertising an unreachable IP.
  if (!ethLinkUp || ethNetif == nullptr) return false;
  esp_netif_ip_info_t info = {};
  if (esp_netif_get_ip_info(ethNetif, &info) != ESP_OK) return false;
  return info.ip.addr != 0;
#else
  return WiFi.status() == WL_CONNECTED;
#endif
}

IPAddress networkIP() {
#if defined(CAM_USE_ETHERNET)
  esp_netif_ip_info_t info = {};
  if (ethNetif == nullptr || esp_netif_get_ip_info(ethNetif, &info) != ESP_OK) {
    return IPAddress(0, 0, 0, 0);
  }
  return IPAddress(info.ip.addr);
#else
  return WiFi.localIP();
#endif
}

#if defined(CAM_USE_ETHERNET)
IPAddress networkMask() {
  esp_netif_ip_info_t info = {};
  if (ethNetif == nullptr || esp_netif_get_ip_info(ethNetif, &info) != ESP_OK) {
    return IPAddress(255, 255, 255, 0);
  }
  return IPAddress(info.netmask.addr);
}
#endif

// Broadcast address of an interface, from its address and mask.
IPAddress broadcastOf(const IPAddress &ip, const IPAddress &mask) {
  return IPAddress(ip[0] | (~mask[0] & 0xFF), ip[1] | (~mask[1] & 0xFF),
                   ip[2] | (~mask[2] & 0xFF), ip[3] | (~mask[3] & 0xFF));
}

// The address discovery beacons should advertise, and the broadcast address of
// the interface they leave from.
//
// The station interface is preferred when it is connected. A camera that is only
// running its access point still advertises itself, but only once a viewer is
// attached to that access point: that is how a laptop joined to RoverCam finds
// the camera without any network setup, and an empty access point has nobody to
// tell.
bool discoveryNetwork(IPAddress &ip, IPAddress &broadcast) {
#if defined(CAM_USE_ETHERNET)
  if (!networkConnected()) return false;
  ip = networkIP();
  broadcast = broadcastOf(ip, networkMask());
  return ip != IPAddress(0, 0, 0, 0);
#else
  if (WiFi.status() == WL_CONNECTED) {
    ip = WiFi.localIP();
    broadcast = broadcastOf(ip, WiFi.subnetMask());
    return ip != IPAddress(0, 0, 0, 0);
  }
  if (WiFi.softAPgetStationNum() > 0) {
    ip = WiFi.softAPIP();
    // The access point is always 192.168.4.0/24; the firmware never changes it.
    broadcast = broadcastOf(ip, IPAddress(255, 255, 255, 0));
    return ip != IPAddress(0, 0, 0, 0);
  }
  return false;
#endif
}

// Name of the network in /status: the joined SSID, or "ethernet".
String networkName() {
#if defined(CAM_USE_ETHERNET)
  return "ethernet";
#else
  return WiFi.status() == WL_CONNECTED ? staSsid : String();
#endif
}

// Human-readable address for /status and the serial console.
String networkAddress() {
  if (networkConnected()) return networkIP().toString();
#if defined(CAM_USE_ETHERNET)
  return ethLinkUp ? "no address" : "no link";
#else
  return WiFi.softAPIP().toString();
#endif
}

// Identity advertised in discovery beacons. The ID is the MAC address without
// separators so it survives IP changes; the name is persisted in NVS.
WiFiUDP beaconSocket;
String deviceId;
// Written by /control and read by the beacon, /status and the serial console,
// so it is a fixed buffer copied under a lock rather than a shared String.
char deviceName[33] = {0};
portMUX_TYPE nameMux = portMUX_INITIALIZER_UNLOCKED;

void copyDeviceName(char *out, size_t len) {
  if (len == 0) return;
  portENTER_CRITICAL(&nameMux);
  size_t n = strlen(deviceName);
  if (n >= len) n = len - 1;
  memcpy(out, deviceName, n);
  out[n] = 0;
  portEXIT_CRITICAL(&nameMux);
}

String apSsid;
String mdnsName;
uint32_t lastBeaconAt = 0;
bool beaconAnnounced = false;

int frameSize = 9;   // SVGA
int quality = 12;
bool flipVertical = false;
bool flipHorizontal = false;

uint32_t frameCount = 0;
unsigned fps = 0;
uint32_t fpsStamp = 0;
uint32_t restartAt = 0;

const char kIndexPage[] = R"HTML(<!doctype html>
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Rover Camera</title>
<style>
:root{color-scheme:dark}
*{box-sizing:border-box}
body{margin:0;background:#0b0d10;color:#e7ecf3;font:14px/1.5 -apple-system,system-ui,sans-serif;display:flex;flex-direction:column;min-height:100vh}
header{display:flex;align-items:center;gap:10px;padding:13px 18px;border-bottom:1px solid #1d232b}
h1{font-size:15px;font-weight:600;margin:0;letter-spacing:.2px}
.dot{width:7px;height:7px;border-radius:50%;background:#37d67a;box-shadow:0 0 10px #37d67a}
.pill{margin-left:auto;display:flex;gap:16px;align-items:center;font-size:12px;color:#93a1b3}
a{color:#7cc4ff;text-decoration:none}
a:hover{text-decoration:underline}
main{flex:1;display:grid;place-items:center;padding:18px;min-height:0}
.frame{width:100%;max-width:1180px;background:#05070a;border:1px solid #1d232b;border-radius:12px;overflow:hidden;display:grid;place-items:center}
img{display:block;width:100%;height:auto;max-height:calc(100vh - 210px);object-fit:contain;background:#05070a}
footer{display:flex;flex-wrap:wrap;gap:18px;align-items:center;padding:12px 18px;border-top:1px solid #1d232b;font-size:13px}
label{display:flex;gap:8px;align-items:center;color:#93a1b3}
select{background:#121821;color:#e7ecf3;border:1px solid #26303c;border-radius:7px;padding:5px 8px;font:inherit}
.err{color:#ff8a8a}
</style></head>
<body>
<header><span class="dot"></span><h1>Rover Camera</h1>
<div class="pill"><span id="fps">&mdash;</span><a href="/wifi">WiFi</a></div></header>
<main><div class="frame"><img id="feed" alt="live camera"></div></main>
<footer>
<label>Resolution <select id="fs"></select></label>
<label>Quality <select id="q">
<option value="8">Best</option>
<option value="12">High</option>
<option value="20">Medium</option>
<option value="32">Low</option>
</select></label>
<label>Flip <select id="flip">
<option value="0">Off</option>
<option value="1">Vertical</option>
<option value="2">Horizontal</option>
<option value="3">Both</option>
</select></label>
<a href="/capture" target="_blank">Snapshot</a>
<a href="/status" target="_blank">Status</a>
</footer>
<script>
const fs=document.getElementById('fs'),q=document.getElementById('q'),flip=document.getElementById('flip');
const feed=document.getElementById('feed');
const state={flip:0};
const streamUrl='http://'+location.hostname+':81/stream';
const set=async(v,val)=>{try{await fetch('/control?var='+v+'&val='+val)}catch(e){}};
const reconnect=()=>{feed.src=streamUrl+'?t='+Date.now();};
feed.onerror=()=>setTimeout(reconnect,1200);
reconnect();
fs.onchange=async()=>{await set('framesize',fs.value);setTimeout(reconnect,1400);};
q.onchange=async()=>{await set('quality',q.value);setTimeout(reconnect,1400);};
flip.onchange=()=>{state.flip=+flip.value;set('vflip',state.flip&1?1:0);set('hmirror',state.flip&2?1:0);};
const poll=async()=>{
  try{
    const j=await (await fetch('/status',{cache:'no-store'})).json();
    document.getElementById('fps').textContent=j.camera?(j.fps+' fps \u00b7 '+j.resolution):'camera unavailable';
    if(!fs.dataset.built && j.sizes && j.sizes.length){
      fs.innerHTML=j.sizes.map(s=>'<option value="'+s[0]+'">'+s[1]+'</option>').join('');
      fs.dataset.built='1';
    }
    if(document.activeElement!==fs)fs.value=j.framesize;
    if(document.activeElement!==q)q.value=j.quality;
    if(document.activeElement!==flip)flip.value=(j.vflip?1:0)|(j.hmirror?2:0);
  }catch(e){document.getElementById('fps').textContent='offline';}
  setTimeout(poll,1000);
};
poll();
</script>
</body></html>)HTML";

#if !defined(CAM_USE_ETHERNET)
const char kWifiPage[] = R"HTML(<!doctype html>
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Camera WiFi</title>
<style>
:root{color-scheme:dark}
*{box-sizing:border-box}
body{margin:0;background:#0b0d10;color:#e7ecf3;font:14px/1.6 -apple-system,system-ui,sans-serif;display:grid;place-items:center;min-height:100vh;padding:24px}
.card{width:100%;max-width:420px;background:#0f141b;border:1px solid #1d232b;border-radius:14px;padding:22px}
h1{font-size:16px;margin:0 0 4px}
p{margin:0 0 18px;color:#93a1b3;font-size:13px}
label{display:block;margin:14px 0 6px;color:#93a1b3;font-size:12px;text-transform:uppercase;letter-spacing:.6px}
input{width:100%;background:#121821;border:1px solid #26303c;border-radius:8px;color:#e7ecf3;padding:9px 11px;font:inherit}
button{margin-top:20px;width:100%;background:#2563eb;border:0;border-radius:8px;color:#fff;padding:11px;font:inherit;font-weight:600;cursor:pointer}
button.ghost{background:transparent;border:1px solid #26303c;color:#93a1b3;margin-top:10px}
a{color:#7cc4ff;text-decoration:none}
</style></head>
<body>
<div class="card">
<h1>Camera network</h1>
<p>Join the rover's WiFi so the feed is reachable on that network. The setup access point stays available as a fallback.</p>
<form method="post" action="/save">
<label for="ssid">Network name</label>
<input id="ssid" name="ssid" autocomplete="off" autocapitalize="none" autocorrect="off" required>
<label for="pass">Password</label>
<input id="pass" name="pass" type="password" autocomplete="off">
<button type="submit">Save and reboot</button>
</form>
<form method="post" action="/forget">
<button class="ghost" type="submit">Forget saved network</button>
</form>
<p style="margin-top:18px"><a href="/">&larr; Back to camera</a></p>
</div>
</body></html>)HTML";
#endif  // !CAM_USE_ETHERNET

const char *frameSizeLabel(int value) {
  for (int i = 0; i < frameOptionCount; i++) {
    if (frameOptions[i].value == value) return frameOptions[i].label;
  }
  return "unknown";
}

bool validFrameSize(int value) {
  for (int i = 0; i < frameOptionCount; i++) {
    if (frameOptions[i].value == value) return true;
  }
  return false;
}

// Decodes one urlencoded value into out. The length check is on the decoded
// bytes: '&' and spaces triple in size when encoded, so a valid SSID or
// password can be longer on the wire than in the buffer that holds it.
bool decodeFormValue(const char *value, size_t valueLen, char *out, size_t len) {
  if (len == 0) return false;
  size_t decoded = 0;
  for (size_t i = 0; i < valueLen;) {
    char c;
    if (value[i] == '+') {
      c = ' ';
      i += 1;
    } else if (value[i] == '%' && i + 2 < valueLen && isxdigit(value[i + 1]) &&
               isxdigit(value[i + 2])) {
      char hex[3] = {value[i + 1], value[i + 2], 0};
      c = static_cast<char>(strtol(hex, nullptr, 16));
      i += 3;
    } else {
      c = value[i];
      i += 1;
    }
    if (decoded + 1 >= len) return false;
    out[decoded++] = c;
  }
  out[decoded] = 0;
  return true;
}

// Reads the whole form body once per request. A urlencoded form is tiny, so a
// bounded read is enough; a larger body is rejected instead of truncated.
bool readFormBody(httpd_req_t *req, String &body) {
  if (req->content_len == 0 || !body.isEmpty()) return true;
  if (req->content_len > 512) {
    Serial.printf("form body too large: %u bytes\n", static_cast<unsigned>(req->content_len));
    // The body is left unread. Close the connection so those bytes cannot be
    // parsed as the next request on a keep-alive socket.
    httpd_resp_set_hdr(req, "Connection", "close");
    return false;
  }

  body.reserve(req->content_len);
  char chunk[64];
  size_t remaining = req->content_len;
  while (remaining > 0) {
    size_t want = remaining < sizeof(chunk) ? remaining : sizeof(chunk);
    int received = httpd_req_recv(req, chunk, want);
    if (received <= 0) return false;
    body.concat(chunk, static_cast<unsigned>(received));
    remaining -= received;
  }
  return true;
}

// Reads one value from a urlencoded string. Missing and present-but-invalid are
// different answers: a missing password means an open network, while one that
// does not fit must not be silently saved as empty.
enum FormResult { kFormMissing, kFormOk, kFormInvalid };

FormResult formField(const char *data, const char *key, char *out, size_t len) {
  const size_t keyLen = strlen(key);
  const char *cursor = data;
  while (*cursor) {
    const char *amp = strchr(cursor, '&');
    const char *end = amp ? amp : cursor + strlen(cursor);
    const char *equals = static_cast<const char *>(memchr(cursor, '=', end - cursor));
    if (equals && static_cast<size_t>(equals - cursor) == keyLen &&
        strncmp(cursor, key, keyLen) == 0) {
      size_t valueLen = end - equals - 1;
      return decodeFormValue(equals + 1, valueLen, out, len) ? kFormOk : kFormInvalid;
    }
    if (!amp) break;
    cursor = amp + 1;
  }
  return kFormMissing;
}

// Reads one form value from either the query string or a urlencoded POST body.
// The body is read once and shared by all the fields of the request.
FormResult formValue(httpd_req_t *req, String &body, const char *key, char *out, size_t len) {
  if (req->content_len > 0) {
    if (!readFormBody(req, body)) return kFormInvalid;
    return formField(body.c_str(), key, out, len);
  }

  char query[192] = {0};
  if (httpd_req_get_url_query_str(req, query, sizeof(query)) != ESP_OK) return kFormMissing;
  return formField(query, key, out, len);
}

#ifdef CAMERA_DISABLED
bool cameraInit() {
  cameraError = ESP_ERR_NOT_SUPPORTED;
  return false;
}

// Nothing to rebuild, but clear the flag the loop set so a later settings change
// can trigger another attempt.
void restartCamera() { cameraRebooting = false; }
#else
// A camera that powered up before the ESP32 can latch its SCCB lines and never
// answer; the driver reports that as a busy bus and gives up for good. Pulsing
// power-down and clocking any stuck slave free lets the probe start clean.
void resetSensorBus() {
#if PWDN_GPIO_NUM >= 0
  pinMode(PWDN_GPIO_NUM, OUTPUT);
  digitalWrite(PWDN_GPIO_NUM, HIGH);
  delay(30);
  digitalWrite(PWDN_GPIO_NUM, LOW);
  delay(120);
#endif
  pinMode(SIOC_GPIO_NUM, OUTPUT);
  digitalWrite(SIOC_GPIO_NUM, HIGH);
  pinMode(SIOD_GPIO_NUM, INPUT_PULLUP);
  delayMicroseconds(5);
  for (int i = 0; i < 9; i++) {
    digitalWrite(SIOC_GPIO_NUM, LOW);
    delayMicroseconds(10);
    digitalWrite(SIOC_GPIO_NUM, HIGH);
    delayMicroseconds(10);
  }
  // STOP condition: data rises while the clock is high.
  pinMode(SIOD_GPIO_NUM, OUTPUT);
  digitalWrite(SIOD_GPIO_NUM, LOW);
  delayMicroseconds(10);
  digitalWrite(SIOD_GPIO_NUM, HIGH);
  delayMicroseconds(10);
  pinMode(SIOD_GPIO_NUM, INPUT_PULLUP);
}

bool cameraStart(framesize_t size) {
  camera_config_t config = {};
  config.ledc_channel = LEDC_CHANNEL_0;
  config.ledc_timer = LEDC_TIMER_0;
  config.pin_pwdn = PWDN_GPIO_NUM;
  config.pin_reset = RESET_GPIO_NUM;
  config.pin_xclk = XCLK_GPIO_NUM;
  config.pin_sccb_sda = SIOD_GPIO_NUM;
  config.pin_sccb_scl = SIOC_GPIO_NUM;
  config.pin_d7 = Y9_GPIO_NUM;
  config.pin_d6 = Y8_GPIO_NUM;
  config.pin_d5 = Y7_GPIO_NUM;
  config.pin_d4 = Y6_GPIO_NUM;
  config.pin_d3 = Y5_GPIO_NUM;
  config.pin_d2 = Y4_GPIO_NUM;
  config.pin_d1 = Y3_GPIO_NUM;
  config.pin_d0 = Y2_GPIO_NUM;
  config.pin_vsync = VSYNC_GPIO_NUM;
  config.pin_href = HREF_GPIO_NUM;
  config.pin_pclk = PCLK_GPIO_NUM;
  config.xclk_freq_hz = 20000000;
  config.pixel_format = PIXFORMAT_JPEG;
  config.frame_size = size;
  config.jpeg_quality = quality;
  config.fb_count = 2;
  // The AI Thinker board has no PSRAM, so its buffers have to live in DRAM.
  config.fb_location = psramFound() ? CAMERA_FB_IN_PSRAM : CAMERA_FB_IN_DRAM;
  config.grab_mode = CAMERA_GRAB_LATEST;

  resetSensorBus();
  cameraError = esp_camera_init(&config);
  if (cameraError != ESP_OK) {
    if (!cameraRetryLogged) {
      cameraRetryLogged = true;
      Serial.printf("camera init failed: 0x%04x, retrying every %us\n", cameraError,
                    static_cast<unsigned>(kCameraRetryMs / 1000));
    }
    return false;
  }
  cameraRetryLogged = false;

  sensor_t *sensor = esp_camera_sensor_get();
  sensorPid = sensor->id.PID;

  if (sensorPid == OV3660_PID && frameOptions != kOv3660Sizes) {
    frameOptions = kOv3660Sizes;
    frameOptionCount = sizeof(kOv3660Sizes) / sizeof(kOv3660Sizes[0]);
  }

  sensor->set_vflip(sensor, flipVertical);
  sensor->set_hmirror(sensor, flipHorizontal);
  Serial.printf("camera ready: PID 0x%04x at %s\n", sensorPid, frameSizeLabel(frameSize));
  return true;
}

bool cameraInit() {
  // Identify the sensor first: the OV3660 only reports its real resolutions
  // once initialised, and the supported-size table depends on the sensor.
  if (!cameraStart(FRAMESIZE_SVGA)) return false;

  if (sensorPid == OV3660_PID) {
    // SVGA on this sensor is 480x320. Prefer 640x480, the size it streams
    // reliably, but keep a size picked before a retry if it is supported.
    if (!validFrameSize(frameSize) || frameSize == FRAMESIZE_SVGA) frameSize = 10;
  }
  if (!validFrameSize(frameSize)) frameSize = FRAMESIZE_SVGA;

  // The identification start left the sensor at SVGA. Re-init at the requested
  // size so a retry never reports one resolution while capturing another.
  if (frameSize == FRAMESIZE_SVGA) return true;
  esp_camera_deinit();
  return cameraStart(static_cast<framesize_t>(frameSize));
}

void restartCamera() {
  // The loop marked the camera as rebooting under the lock before calling, so
  // no new claim can come in while the sensor is torn down.
  if (cameraReady) esp_camera_deinit();
  bool started = cameraStart(static_cast<framesize_t>(frameSize));

  // Publish both halves of the new state together: a waiting stream must not
  // see "ready" before "not rebooting".
  portENTER_CRITICAL(&streamStateMux);
  cameraReady = started;
  cameraRebooting = false;
  portEXIT_CRITICAL(&streamStateMux);
}
#endif

// Claims the sensor for a stream or a snapshot. A claim waits out a camera
// restart when asked to, and otherwise fails so the caller can answer 503
// instead of touching a sensor that is being torn down.
bool claimCamera(bool waitForRestart) {
  const uint32_t waitUntil = millis() + 2500;
  while (true) {
    bool claimed = false;
    portENTER_CRITICAL(&streamStateMux);
    claimed = cameraReady && !cameraRebooting && !pendingRestart;
    if (claimed) activeStreams = activeStreams + 1;
    portEXIT_CRITICAL(&streamStateMux);
    if (claimed) return true;
    if (!waitForRestart || millis() >= waitUntil) return false;
    delay(20);
  }
}

void releaseCamera() {
  portENTER_CRITICAL(&streamStateMux);
  activeStreams = activeStreams - 1;
  portEXIT_CRITICAL(&streamStateMux);
}

// Holds a camera claim for the lifetime of a scope, so every return path gives
// it back and a restart is never blocked by an early error response.
struct CameraClaim {
  bool held;
  explicit CameraClaim(bool waitForRestart = false) : held(claimCamera(waitForRestart)) {}
  ~CameraClaim() { if (held) releaseCamera(); }
};

esp_err_t indexHandler(httpd_req_t *req) {
  httpd_resp_set_type(req, "text/html; charset=utf-8");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  return httpd_resp_send(req, kIndexPage, HTTPD_RESP_USE_STRLEN);
}

esp_err_t wifiPageHandler(httpd_req_t *req) {
  httpd_resp_set_type(req, "text/html; charset=utf-8");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
#if defined(CAM_USE_ETHERNET)
  return httpd_resp_send(req,
      "<!doctype html><html><body style=\"background:#0b0d10;color:#e7ecf3;"
      "font:14px -apple-system,system-ui,sans-serif;padding:32px\">"
      "<h1 style=\"font-size:16px\">Ethernet</h1><p>This camera is wired. It takes "
      "its address over DHCP on the network the cable is plugged into, so there "
      "is nothing to configure here.</p></body></html>", HTTPD_RESP_USE_STRLEN);
#else
  return httpd_resp_send(req, kWifiPage, HTTPD_RESP_USE_STRLEN);
#endif
}

// A JSON string field cannot contain quotes, backslashes, or control characters,
// so names are cleaned before they are stored or advertised.
String sanitizeName(const String &raw) {
  String cleaned;
  for (size_t i = 0; i < raw.length() && cleaned.length() < 32; i++) {
    char c = raw[i];
    cleaned += (c == '"' || c == '\\' || c < 0x20) ? ' ' : c;
  }
  cleaned.trim();
  return cleaned;
}

void applyName(const String &raw) {
  String cleaned = sanitizeName(raw);
  if (cleaned.isEmpty()) return;
  char next[sizeof(deviceName)];
  snprintf(next, sizeof(next), "%s", cleaned.c_str());
  portENTER_CRITICAL(&nameMux);
  memcpy(deviceName, next, sizeof(deviceName));
  portEXIT_CRITICAL(&nameMux);
  prefs.putString("name", cleaned);
  Serial.printf("camera name set to '%s'\n", cleaned.c_str());
}

// Identity is built once at boot: the ID comes from the MAC (so it survives IP
// changes and reboots) and the name from NVS. The default name ends in the last
// four MAC digits so several identical boards can be told apart.
void buildDeviceIdentity() {
  // Read the eFuse MAC instead of asking the WiFi driver: this runs before the
  // interfaces are up, and the driver reports all zeros until they are.
  uint8_t macBytes[6] = {0};
  esp_read_mac(macBytes, ESP_MAC_WIFI_STA);
  char mac[13];
  snprintf(mac, sizeof(mac), "%02x%02x%02x%02x%02x%02x", macBytes[0], macBytes[1],
           macBytes[2], macBytes[3], macBytes[4], macBytes[5]);
  deviceId = mac;

  // The access point and mDNS names carry the last four MAC digits: three
  // cameras on one desk would otherwise fight over the same names.
  String suffix = deviceId.substring(deviceId.length() - 4);
  mdnsName = "rovercam-" + suffix;
  suffix.toUpperCase();
  apSsid = "RoverCam-" + suffix;

  String saved = prefs.getString("name", "");
  String initial = saved.isEmpty() ? ("ESP32 cam " + suffix) : sanitizeName(saved);
  if (initial.isEmpty()) initial = "ESP32 cam " + suffix;
  snprintf(deviceName, sizeof(deviceName), "%s", initial.c_str());
}

void sendBeacon() {
  // With no reachable address there is nothing to advertise: on WiFi that is
  // before the board joins a network or while nobody is attached to its access
  // point, on Ethernet it is before the cable is in and DHCP has answered.
  IPAddress ip;
  IPAddress subnetBroadcast;
  if (!discoveryNetwork(ip, subnetBroadcast)) return;

  char name[sizeof(deviceName)];
  copyDeviceName(name, sizeof(name));

  char payload[352];
  int length = snprintf(
      payload, sizeof(payload),
      "{\"proto\":\"%s\",\"v\":%d,\"id\":\"%s\",\"name\":\"%s\",\"ip\":\"%s\",\"port\":%u,"
      "\"streamPort\":%u,\"fw\":\"%s\",\"res\":\"%s\",\"framesize\":%d,\"quality\":%d,\"fps\":%u}",
      kProtocol, kProtocolVersion, deviceId.c_str(), name, ip.toString().c_str(),
      static_cast<unsigned>(kHttpPort), static_cast<unsigned>(kStreamPort), kFirmwareVersion,
      frameSizeLabel(frameSize), frameSize, quality, fps);
  if (length <= 0 || length >= static_cast<int>(sizeof(payload))) return;

  // Send to the global broadcast and to the broadcast address of the interface
  // that is actually up, since a router may drop one of the two.
  beaconSocket.beginPacket(IPAddress(255, 255, 255, 255), kBeaconPort);
  beaconSocket.write(reinterpret_cast<const uint8_t *>(payload), length);
  int sent = beaconSocket.endPacket();

  if (subnetBroadcast != IPAddress(255, 255, 255, 255)) {
    beaconSocket.beginPacket(subnetBroadcast, kBeaconPort);
    beaconSocket.write(reinterpret_cast<const uint8_t *>(payload), length);
    sent = beaconSocket.endPacket();
  }

  // One line at the first beacon shows discovery is leaving the interface DHCP
  // put us on, which is the only way to confirm it from the serial console.
  if (sent && !beaconAnnounced) {
    beaconAnnounced = true;
    Serial.printf("discovery beacon from %s to %s:%u\n", ip.toString().c_str(),
                  subnetBroadcast.toString().c_str(), kBeaconPort);
  }
}

esp_err_t statusHandler(httpd_req_t *req) {
  char sizes[192] = {0};
  int offset = 0;
  for (int i = 0; i < frameOptionCount && offset < static_cast<int>(sizeof(sizes)) - 32; i++) {
    offset += snprintf(sizes + offset, sizeof(sizes) - offset, "%s[%d,\"%s\"]",
                       i ? "," : "", frameOptions[i].value, frameOptions[i].label);
  }

  char name[sizeof(deviceName)];
  copyDeviceName(name, sizeof(name));

  char json[800];
  snprintf(json, sizeof(json),
           "{\"proto\":\"%s\",\"v\":%d,\"id\":\"%s\",\"name\":\"%s\",\"fw\":\"%s\","
           "\"port\":%u,\"streamPort\":%u,\"camera\":%s,\"error\":%d,\"framesize\":%d,\"resolution\":\"%s\","
           "\"quality\":%d,\"fps\":%u,\"sizes\":[%s],\"vflip\":%d,\"hmirror\":%d,"
           "\"ap\":\"%s\",\"sta\":\"%s\",\"ip\":\"%s\"}",
           kProtocol, kProtocolVersion, deviceId.c_str(), name, kFirmwareVersion,
           static_cast<unsigned>(kHttpPort), static_cast<unsigned>(kStreamPort),
           cameraReady ? "true" : "false",
           static_cast<int>(cameraError), frameSize, frameSizeLabel(frameSize), quality, fps, sizes,
           flipVertical ? 1 : 0, flipHorizontal ? 1 : 0,
           apSsid.c_str(), networkName().c_str(), networkAddress().c_str());

  httpd_resp_set_type(req, "application/json");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
  return httpd_resp_send(req, json, HTTPD_RESP_USE_STRLEN);
}

esp_err_t streamHandler(httpd_req_t *req) {
  // Claim the camera before the first frame, so a settings change cannot put it
  // into its restart between the check and the capture.
  if (!claimCamera(true)) {
    // Still being rebuilt: answer 503 so the viewer retries instead of blocking
    // this server's only task on a frame that never comes.
    httpd_resp_set_status(req, "503 Service Unavailable");
    httpd_resp_set_hdr(req, "Retry-After", "2");
    return httpd_resp_send(req, "camera restarting", HTTPD_RESP_USE_STRLEN);
  }

  char contentType[80];
  snprintf(contentType, sizeof(contentType), "multipart/x-mixed-replace; boundary=%s", kBoundary);
  httpd_resp_set_status(req, "200 OK");
  httpd_resp_set_type(req, contentType);
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");

  char boundary[64];
  snprintf(boundary, sizeof(boundary), "\r\n--%s\r\n", kBoundary);

  const int generation = streamGeneration;

  char partHeader[80];
  esp_err_t outcome = ESP_OK;
  while (generation == streamGeneration) {
    if (!cameraReady || cameraRebooting) break;
    camera_fb_t *frame = esp_camera_fb_get();
    if (!frame) {
      Serial.println("frame capture failed");
      outcome = ESP_FAIL;
      break;
    }

    esp_err_t result = httpd_resp_send_chunk(req, boundary, strlen(boundary));
    if (result == ESP_OK) {
      int headerLen = snprintf(partHeader, sizeof(partHeader),
                               "Content-Type: image/jpeg\r\nContent-Length: %u\r\n\r\n",
                               static_cast<unsigned>(frame->len));
      result = httpd_resp_send_chunk(req, partHeader, headerLen);
    }
    if (result == ESP_OK) {
      result = httpd_resp_send_chunk(req, reinterpret_cast<const char *>(frame->buf), frame->len);
    }

    esp_camera_fb_return(frame);
    frameCount++;

    if (result != ESP_OK) break;  // client went away
  }

  releaseCamera();
  // End the chunked body. Without this the client is left holding an open
  // socket that never sends another byte, so it cannot tell the stream ended
  // and never reconnects.
  httpd_resp_send_chunk(req, nullptr, 0);
  return outcome;
}

esp_err_t captureHandler(httpd_req_t *req) {
  // A snapshot uses the sensor just like a stream, so it holds the same claim
  // and cannot grab a frame from a camera that is being re-initialised.
  CameraClaim claim;
  if (!claim.held) {
    httpd_resp_set_status(req, "503 Service Unavailable");
    httpd_resp_set_hdr(req, "Retry-After", "1");
    return httpd_resp_send(req, "camera restarting", HTTPD_RESP_USE_STRLEN);
  }

  camera_fb_t *frame = esp_camera_fb_get();
  if (!frame) return httpd_resp_send_err(req, HTTPD_500_INTERNAL_SERVER_ERROR, "capture failed");

  httpd_resp_set_type(req, "image/jpeg");
  httpd_resp_set_hdr(req, "Content-Disposition", "inline; filename=snapshot.jpg");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
  esp_err_t result = httpd_resp_send(req, reinterpret_cast<const char *>(frame->buf), frame->len);
  esp_camera_fb_return(frame);
  return result;
}

esp_err_t controlHandler(httpd_req_t *req) {
  char var[24] = {0};
  char value[48] = {0};
  String body;

  if (formValue(req, body, "var", var, sizeof(var)) != kFormOk ||
      formValue(req, body, "val", value, sizeof(value)) != kFormOk) {
    return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "expected var and val");
  }

  // Names are text, so they are handled before the numeric controls.
  if (strcmp(var, "name") == 0) {
    String cleaned = sanitizeName(value);
    if (cleaned.isEmpty()) {
      return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "name required");
    }
    applyName(cleaned);

    char json[128];
    snprintf(json, sizeof(json), "{\"ok\":true,\"var\":\"name\",\"name\":\"%s\"}",
             cleaned.c_str());
    httpd_resp_set_type(req, "application/json");
    httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
    return httpd_resp_send(req, json, HTTPD_RESP_USE_STRLEN);
  }

  int val = atoi(value);
  // A flip or quality write has to land on the sensor after a restart that is
  // already under way, but fail fast when the camera is simply down.
  CameraClaim claim(cameraRebooting || pendingRestart);
  sensor_t *sensor = claim.held ? esp_camera_sensor_get() : nullptr;

  if (strcmp(var, "framesize") == 0) {
    if (!validFrameSize(val)) {
      return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "unsupported frame size");
    }
    frameSize = val;
    streamGeneration = streamGeneration + 1;
    pendingRestart = true;
  } else if (strcmp(var, "quality") == 0) {
    if (val < 5 || val > 63) {
      return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "quality out of range");
    }
    quality = val;
    // Quality only rewrites the sensor's quantisation tables, so it can be
    // applied to a running sensor. Restarting would drop every open stream.
    if (!sensor || sensor->set_quality(sensor, quality) != 0) {
      streamGeneration = streamGeneration + 1;
      pendingRestart = true;
    }
  } else if (strcmp(var, "vflip") == 0) {
    flipVertical = val != 0;
    // Saved so a board mounted upside down keeps its orientation across
    // reboots, without anyone setting it again.
    prefs.putBool("vflip", flipVertical);
    if (sensor) sensor->set_vflip(sensor, flipVertical);
  } else if (strcmp(var, "hmirror") == 0) {
    flipHorizontal = val != 0;
    // Some modules, like the XIAO Sense, image the scene mirrored.
    prefs.putBool("hmirror", flipHorizontal);
    if (sensor) sensor->set_hmirror(sensor, flipHorizontal);
  } else {
    return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "unknown control");
  }

  httpd_resp_set_type(req, "application/json");
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
  char json[96];
  snprintf(json, sizeof(json), "{\"ok\":true,\"var\":\"%s\",\"val\":%d}", var, val);
  return httpd_resp_send(req, json, HTTPD_RESP_USE_STRLEN);
}

esp_err_t saveHandler(httpd_req_t *req) {
#if defined(CAM_USE_ETHERNET)
  return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST,
                             "this build uses ethernet; there is no network to save");
#else
  char ssid[64] = {0};
  char pass[64] = {0};
  String body;

  FormResult ssidResult = formValue(req, body, "ssid", ssid, sizeof(ssid));
  if (ssidResult != kFormOk || ssid[0] == 0) {
    return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST,
                               ssidResult == kFormInvalid ? "network name too long"
                                                          : "network name required");
  }
  FormResult passResult = formValue(req, body, "pass", pass, sizeof(pass));
  if (passResult == kFormInvalid) {
    return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST, "password too long");
  }

  prefs.putString("ssid", ssid);
  prefs.putString("pass", pass);
  Serial.printf("saving network '%s', restarting\n", ssid);

  httpd_resp_set_type(req, "text/html; charset=utf-8");
  httpd_resp_sendstr(req,
                     "<!doctype html><html><body style=\"background:#0b0d10;color:#e7ecf3;"
                     "font:14px -apple-system,sans-serif;padding:32px\">"
                     "<h1 style=\"font-size:16px\">Saved</h1><p>Rebooting and joining "
                     "the network. This page will stop responding.</p></body></html>");
  restartAt = millis() + 1200;
  return ESP_OK;
#endif
}

esp_err_t forgetHandler(httpd_req_t *req) {
#if defined(CAM_USE_ETHERNET)
  return httpd_resp_send_err(req, HTTPD_400_BAD_REQUEST,
                             "this build uses ethernet; there is no network to forget");
#else
  prefs.remove("ssid");
  prefs.remove("pass");
  Serial.println("cleared saved network, restarting");

  httpd_resp_set_type(req, "text/html; charset=utf-8");
  httpd_resp_sendstr(req,
                     "<!doctype html><html><body style=\"background:#0b0d10;color:#e7ecf3;"
                     "font:14px -apple-system,sans-serif;padding:32px\">"
                     "<h1 style=\"font-size:16px\">Cleared</h1><p>Rebooting into setup mode "
                     "at http://192.168.4.1.</p></body></html>");
  restartAt = millis() + 1200;
  return ESP_OK;
#endif
}

// Old clients (and anyone opening http://<ip>/stream in a browser) are sent to
// the dedicated stream port instead of being served from this server.
esp_err_t streamRedirectHandler(httpd_req_t *req) {
  char host[64] = {0};
  if (httpd_req_get_hdr_value_str(req, "Host", host, sizeof(host)) != ESP_OK) {
    snprintf(host, sizeof(host), "%s", networkIP().toString().c_str());
  }
  char *colon = strrchr(host, ':');
  if (colon) *colon = 0;

  char location[96];
  snprintf(location, sizeof(location), "http://%s:%u/stream", host, kStreamPort);
  httpd_resp_set_status(req, "302 Found");
  httpd_resp_set_hdr(req, "Location", location);
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  return httpd_resp_send(req, "", 0);
}

void startServer() {
  httpd_config_t config = HTTPD_DEFAULT_CONFIG();
  config.max_uri_handlers = 12;
  config.max_open_sockets = 4;
  config.stack_size = 8192;
  config.lru_purge_enable = true;

  if (httpd_start(&server, &config) != ESP_OK) {
    Serial.println("failed to start http server");
    return;
  }

  httpd_uri_t routes[] = {
    {"/",          HTTP_GET,  indexHandler,    nullptr},
    {"/stream",    HTTP_GET,  streamRedirectHandler, nullptr},
    {"/capture",   HTTP_GET,  captureHandler,  nullptr},
    {"/status",    HTTP_GET,  statusHandler,   nullptr},
    {"/control",   HTTP_GET,  controlHandler,  nullptr},
    {"/control",   HTTP_POST, controlHandler,  nullptr},
    {"/wifi",      HTTP_GET,  wifiPageHandler, nullptr},
    {"/save",      HTTP_POST, saveHandler,     nullptr},
    {"/save",      HTTP_GET,  saveHandler,     nullptr},
    {"/forget",    HTTP_POST, forgetHandler,   nullptr},
    {"/forget",    HTTP_GET,  forgetHandler,   nullptr},
  };
  for (auto &route : routes) httpd_register_uri_handler(server, &route);

  Serial.println("http server listening on port 80");
}

// One long-lived MJPEG stream per viewer. This server is separate from the one
// above so a viewer cannot starve the status and control endpoints.
void startStreamServer() {
  httpd_config_t config = HTTPD_DEFAULT_CONFIG();
  config.server_port = kStreamPort;
  // Two servers cannot share the default control port, or the second one fails
  // with EADDRINUSE and never listens.
  config.ctrl_port = 32769;
  config.max_uri_handlers = 1;
  config.max_open_sockets = 3;
  config.stack_size = 8192;
  config.lru_purge_enable = true;

  if (httpd_start(&streamServer, &config) != ESP_OK) {
    Serial.println("failed to start stream server");
    return;
  }

  httpd_uri_t stream = {"/stream", HTTP_GET, streamHandler, nullptr};
  httpd_register_uri_handler(streamServer, &stream);

  Serial.printf("stream server listening on port %u\n", kStreamPort);
}

void printStatus() {
  char name[sizeof(deviceName)];
  copyDeviceName(name, sizeof(name));
  Serial.printf("id=%s name='%s' camera=%s fps=%u size=%s quality=%d net=%s ip=%s\n",
                deviceId.c_str(), name, cameraReady ? "ready" : "failed", fps,
                frameSizeLabel(frameSize), quality, networkName().c_str(),
                networkAddress().c_str());
}

#if !defined(CAM_USE_ETHERNET)
void connectWifi() {
  if (staSsid.isEmpty() || WiFi.status() == WL_CONNECTED) return;

  Serial.printf("joining '%s'\n", staSsid.c_str());
  WiFi.begin(staSsid.c_str(), staPass.c_str());

  uint32_t deadline = millis() + 20000;
  while (millis() < deadline && WiFi.status() != WL_CONNECTED) {
    delay(250);
    Serial.print('.');
  }
  Serial.println();

  if (WiFi.status() == WL_CONNECTED) {
    Serial.printf("joined '%s', address http://%s/\n", staSsid.c_str(),
                  WiFi.localIP().toString().c_str());
  } else {
    Serial.println("not joined, staying on the RoverCam access point");
    staRetryAt = millis() + 30000;
  }
}
#endif  // !CAM_USE_ETHERNET

// Commands arrive over USB serial, one per line. The password is never echoed.
void handleSerialCommand(const String &raw) {
  String line = raw;
  line.trim();
  if (line.isEmpty()) return;

  if (line == "status") {
    printStatus();
    return;
  }

  if (line == "capture") {
    if (!cameraReady) {
      Serial.println("camera not ready");
      return;
    }
    camera_fb_t *frame = esp_camera_fb_get();
    if (!frame) {
      Serial.println("capture failed");
      return;
    }
    Serial.printf("frame %u bytes, %ux%u, format %d\n", static_cast<unsigned>(frame->len),
                  frame->width, frame->height, frame->format);
    esp_camera_fb_return(frame);
    return;
  }

  if (line == "help") {
    Serial.println(
#if defined(CAM_USE_ETHERNET)
        "commands: status | capture"
#else
        "commands: status | capture | wifi <ssid> <password> | wifi clear"
#endif
    );
    return;
  }

#if defined(CAM_USE_ETHERNET)
  if (line == "wifi clear" || line.startsWith("wifi ")) {
    Serial.println("this build uses ethernet; there is no wifi to configure");
    return;
  }
#else
  if (line == "wifi clear") {
    prefs.remove("ssid");
    prefs.remove("pass");
    staSsid = "";
    staPass = "";
    WiFi.disconnect(true);
    Serial.println("saved network cleared");
    printStatus();
    return;
  }

  if (line.startsWith("wifi ")) {
    String rest = line.substring(5);
    int separator = rest.indexOf(' ');
    String ssid = separator < 0 ? rest : rest.substring(0, separator);
    String pass = separator < 0 ? "" : rest.substring(separator + 1);

    if (ssid.isEmpty()) {
      Serial.println("usage: wifi <ssid> <password>");
      return;
    }

    prefs.putString("ssid", ssid);
    prefs.putString("pass", pass);
    staSsid = ssid;
    staPass = pass;
    staRetryAt = 0;

    Serial.printf("joining '%s'\n", ssid.c_str());
    WiFi.disconnect();
    delay(300);
    connectWifi();
    printStatus();
    return;
  }
#endif  // !CAM_USE_ETHERNET

  Serial.println("unknown command, send 'help'");
}

}  // namespace

void setup() {
  Serial.begin(115200);
  delay(600);
  Serial.println();
  Serial.printf("=== Rover camera (%s) ===\n", BOARD_NAME);

  prefs.begin("camera", false);
  staSsid = prefs.getString("ssid", "");
  staPass = prefs.getString("pass", "");
  flipVertical = prefs.getBool("vflip", false);
  flipHorizontal = prefs.getBool("hmirror", false);

  buildDeviceIdentity();
  cameraReady = cameraInit();

#if defined(CAM_USE_ETHERNET)
  // Wired only: no access point, no station, nothing stored on the board.
  ethernetStart();
#else
  // Holding BOOT at power-up brings the board back to setup mode.
  pinMode(0, INPUT_PULLUP);
  if (digitalRead(0) == LOW && !staSsid.isEmpty()) {
    Serial.println("BOOT held, clearing saved network");
    prefs.remove("ssid");
    prefs.remove("pass");
    staSsid = "";
    staPass = "";
  }

  WiFi.persistent(false);
  WiFi.mode(WIFI_AP_STA);
  WiFi.setSleep(false);
  WiFi.softAP(apSsid.c_str(), kApPass);
  Serial.printf("access point '%s' at http://%s/\n", apSsid.c_str(),
                WiFi.softAPIP().toString().c_str());

  connectWifi();

  if (MDNS.begin(mdnsName.c_str())) {
    MDNS.addService("http", "tcp", 80);
    Serial.printf("mDNS: http://%s.local/\n", mdnsName.c_str());
  }
#endif

  // The discovery socket is plain lwIP, so it works on either interface.
  beaconSocket.begin(kBeaconPort);

  startServer();
  startStreamServer();

  Serial.printf("open http://%s/\n", networkAddress().c_str());
  Serial.println(
#if defined(CAM_USE_ETHERNET)
      "serial commands: status | capture"
#else
      "serial commands: status | capture | wifi <ssid> <password> | wifi clear"
#endif
  );
  printStatus();
}

void loop() {
  static String serialLine;
  while (Serial.available()) {
    char c = static_cast<char>(Serial.read());
    if (c == '\r') continue;
    if (c == '\n') {
      handleSerialCommand(serialLine);
      serialLine = "";
    } else if (serialLine.length() < 200) {
      serialLine += c;
    }
  }

  if (restartAt && millis() >= restartAt) {
    Serial.println("restarting");
    ESP.restart();
  }

  if (pendingRestart && !cameraRebooting) {
    // Take the restart only when no stream is using the sensor; new streams see
    // the flag and wait for it to finish.
    bool restarting = false;
    portENTER_CRITICAL(&streamStateMux);
    if (activeStreams == 0) {
      restarting = true;
      cameraRebooting = true;
      pendingRestart = false;
    }
    portEXIT_CRITICAL(&streamStateMux);
    if (restarting) restartCamera();
  }

  uint32_t now = millis();
  if (!cameraReady && now >= nextCameraRetryAt) {
    nextCameraRetryAt = now + kCameraRetryMs;
    cameraReady = cameraInit();
    if (cameraReady) {
      Serial.printf("camera ready after retry: PID 0x%04x\n", sensorPid);
      printStatus();
    }
  }
  if (now - fpsStamp >= 1000) {
    fps = frameCount;
    frameCount = 0;
    fpsStamp = now;
  }

  if (now - lastBeaconAt >= kBeaconInterval) {
    lastBeaconAt = now;
    sendBeacon();
  }

#if !defined(CAM_USE_ETHERNET)
  if (!staSsid.isEmpty() && WiFi.status() != WL_CONNECTED && now >= staRetryAt) {
    staRetryAt = now + 30000;
    // Kick the station without waiting for it: the access point is still
    // serving viewers, and its discovery beacons have to keep flowing while the
    // saved network is out of range. connectWifi()'s blocking wait is for boot.
    WiFi.disconnect();
    WiFi.begin(staSsid.c_str(), staPass.c_str());
  }

  // The preferred address changes when a saved station connects or drops;
  // rebind mDNS so .local keeps answering with the reachable interface.
  static bool staWasConnected = WiFi.status() == WL_CONNECTED;
  bool staConnected = WiFi.status() == WL_CONNECTED;
  if (staConnected != staWasConnected) {
    staWasConnected = staConnected;
    MDNS.end();
    if (MDNS.begin(mdnsName.c_str())) {
      MDNS.addService("http", "tcp", 80);
      Serial.printf("mDNS: http://%s.local/\n", mdnsName.c_str());
    }
  }
#else
  // mDNS needs an address to announce, so it starts once DHCP answers and is
  // rebound after a link change so a new lease is announced under the same name.
  static uint32_t nextMdnsAt = 0;
  static bool mdnsStarted = false;
  if (mdnsReset) {
    mdnsReset = false;
    if (mdnsStarted) {
      MDNS.end();
      mdnsStarted = false;
    }
  }
  if (!mdnsStarted && now >= nextMdnsAt) {
    nextMdnsAt = now + 5000;
    if (networkConnected() && MDNS.begin(mdnsName.c_str())) {
      MDNS.addService("http", "tcp", 80);
      mdnsStarted = true;
      Serial.printf("mDNS: http://%s.local/\n", mdnsName.c_str());
    }
  }
#endif

  delay(20);
}
