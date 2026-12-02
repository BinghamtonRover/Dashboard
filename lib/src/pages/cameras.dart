import "dart:async";
import "dart:typed_data";

import "package:flutter/material.dart";

import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";
import "package:rover_dashboard/widgets.dart";

/// A page showing every ESP32 camera the dashboard has found on the network.
///
/// Cameras announce themselves over UDP, so no addresses are configured
/// anywhere. Each tile streams from its own camera, can change that camera's
/// resolution and quality, and can mirror or rotate its feed on screen.
class CamerasPage extends ReusableReactiveWidget<Esp32CamerasModel> {
  /// The index of this view, used by the views selector in the header.
  final int index;

  /// Creates the cameras page for the given view index.
  CamerasPage({required this.index}) : super(models.cameras);

  @override
  Widget build(BuildContext context, Esp32CamerasModel model) => Column(
    children: [
      PageHeader(
        pageIndex: index,
        children: [
          const SizedBox(width: 8),
          Text("Cameras", style: context.textTheme.headlineMedium),
          const SizedBox(width: 12),
          Text(
            "${model.onlineCameraCount} of ${model.allCameras.length} online",
            style: context.textTheme.bodyMedium,
          ),
          const Spacer(),
          if (!model.isListening)
            Tooltip(
              message: model.discoveryError ?? "Camera discovery is not running",
              child: const Icon(Icons.warning_amber, color: Colors.orange),
            ),
          const SizedBox(width: 8),
        ],
      ),
      Expanded(
        child: model.allCameras.isEmpty
            ? _SearchingView(error: model.discoveryError)
            : GridView.extent(
                maxCrossAxisExtent: 560,
                childAspectRatio: 1.15,
                padding: const EdgeInsets.all(8),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [
                  for (final camera in model.allCameras)
                    _CameraTile(
                      // Keep each tile bound to its own camera when the list
                      // order changes, or a reused tile would stream the wrong
                      // one.
                      key: ValueKey(camera.id),
                      camera: camera,
                      model: model,
                    ),
                ],
              ),
      ),
    ],
  );
}

/// Shown while no camera has announced itself yet.
class _SearchingView extends StatelessWidget {
  /// Why discovery is not running, if it is not.
  final String? error;

  const _SearchingView({this.error});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.videocam_off, size: 48),
          const SizedBox(height: 12),
          Text("Searching for ESP32 cameras", style: context.textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            "Cameras announce themselves on UDP $esp32CameraPort every two seconds.\n"
            "They have to be on the same network as this computer.",
            textAlign: TextAlign.center,
            style: context.textTheme.bodyMedium,
          ),
          if (error != null) ...[
            const SizedBox(height: 16),
            Text(
              error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.orange),
            ),
          ],
        ],
      ),
    ),
  );
}

/// One camera: its live feed, its quality settings, and the rover view it
/// feeds.
class _CameraTile extends StatefulWidget {
  final Esp32Camera camera;

  /// The cameras model, used to map this camera to a rover view.
  final Esp32CamerasModel model;

  const _CameraTile({
    required this.camera,
    required this.model,
    super.key,
  });

  @override
  State<_CameraTile> createState() => _CameraTileState();
}

class _CameraTileState extends State<_CameraTile> {
  final ImageLoader _loader = ImageLoader();

  /// Set while the user is dragging the quality slider, so the handle follows
  /// the pointer instead of snapping back to the last beacon.
  double? _pendingQuality;

  /// Set while a resolution change is in flight.
  double? _pendingFrameSize;

  Esp32Camera get camera => widget.camera;

  Esp32CamerasModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    camera.frame.addListener(_onFrame);
    camera.addListener(_onCameraChanged);
    // A camera only streams while a tile is on screen, so opening the cameras
    // page starts its stream and leaving the page releases the camera's
    // bandwidth and the dashboard's decoding work.
    camera.watch();
    _onFrame();
  }

  @override
  void dispose() {
    camera.frame.removeListener(_onFrame);
    camera.removeListener(_onCameraChanged);
    camera.unwatch();
    _loader.dispose();
    super.dispose();
  }

  void _onCameraChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onFrame() {
    final bytes = camera.frame.value;
    if (bytes == null) {
      _loader.image = null;
      return;
    }
    // The loader queues the newest frame if one is already being decoded, so
    // frames that arrive during a decode are not thrown away here.
    unawaited(_showFrame(bytes));
  }

  Future<void> _showFrame(Uint8List bytes) async {
    try {
      await _loader.load(bytes);
    } catch (_) {
      // A truncated or corrupt frame is dropped; the next one repaints the view.
    }
  }

  Widget _preview() {
    if (!camera.isOnline) {
      return const Text("This camera is not sending beacons");
    }
    if (!_loader.hasImage) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          camera.error ?? "Waiting for the first frame...",
          textAlign: TextAlign.center,
        ),
      );
    }
    return InteractiveViewer(
      child: CameraFrameView(
        image: _loader.image!,
        display: model.displayFor(camera.id),
      ),
    );
  }

  Widget _controls() {
    final status = camera.status;
    final sizes = status?.sizes ?? const <Esp32CameraSize>[];
    final frameSize = _pendingFrameSize?.round() ??
        (sizes.any((size) => size.value == camera.beacon.frameSize)
            ? camera.beacon.frameSize
            : sizes.isEmpty
                ? camera.beacon.frameSize
                : sizes.first.value);
    final quality = (_pendingQuality ?? camera.beacon.quality.toDouble())
        .clamp(5.0, 63.0);
    final errorText = camera.error;
    final display = model.displayFor(camera.id);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text("Rover view"),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<CameraName?>(
                  isExpanded: true,
                  value: model.viewOf(camera.id),
                  hint: const Text("Not mapped"),
                  items: [
                    const DropdownMenuItem<CameraName?>(
                      child: Text("Not mapped"),
                    ),
                    for (final name in CameraName.values)
                      if (name != CameraName.CAMERA_NAME_UNDEFINED)
                        DropdownMenuItem<CameraName?>(
                          value: name,
                          child: Text(name.humanName),
                        ),
                  ],
                  onChanged: (view) => unawaited(model.assign(camera, view)),
                ),
              ),
            ],
          ),
          Row(
            children: [
              const Text("Resolution"),
              const SizedBox(width: 12),
              Expanded(
                child: sizes.isEmpty
                    ? Text(
                        status == null ? "Reading camera..." : "Unavailable",
                        style: context.textTheme.bodySmall,
                      )
                    : DropdownButton<int>(
                        isExpanded: true,
                        value: frameSize,
                        items: [
                          for (final size in sizes)
                            DropdownMenuItem(
                              value: size.value,
                              child: Text("${size.label} (${size.value})"),
                            ),
                        ],
                        onChanged: camera.isOnline
                            ? (value) {
                                if (value == null) {
                                  return;
                                }
                                setState(() => _pendingFrameSize = value.toDouble());
                                unawaited(
                                  camera.setFrameSize(value).whenComplete(() {
                                    if (mounted) {
                                      setState(() => _pendingFrameSize = null);
                                    }
                                  }),
                                );
                              }
                            : null,
                      ),
              ),
              if (errorText != null)
                Tooltip(
                  message: errorText,
                  child: const Icon(Icons.error_outline, color: Colors.orange, size: 18),
                ),
            ],
          ),
          Row(
            children: [
              Text("Quality: ${quality.floor()}"),
              Expanded(
                child: Slider(
                  min: 5,
                  max: 63,
                  divisions: 58,
                  value: quality,
                  onChanged: camera.isOnline
                      ? (value) => setState(() => _pendingQuality = value)
                      : null,
                  onChangeEnd: (value) {
                    setState(() => _pendingQuality = null);
                    unawaited(camera.setQuality(value.round()));
                  },
                ),
              ),
            ],
          ),
          Row(
            children: [
              const Text("Display"),
              const Spacer(),
              IconButton(
                tooltip: "Mirror left to right",
                isSelected: display.mirrorHorizontal,
                icon: const Icon(Icons.flip),
                onPressed: () => unawaited(
                  model.setDisplay(
                    camera.id,
                    display.copyWith(
                      mirrorHorizontal: !display.mirrorHorizontal,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: "Mirror top to bottom",
                isSelected: display.mirrorVertical,
                icon: const RotatedBox(quarterTurns: 1, child: Icon(Icons.flip)),
                onPressed: () => unawaited(
                  model.setDisplay(
                    camera.id,
                    display.copyWith(mirrorVertical: !display.mirrorVertical),
                  ),
                ),
              ),
              IconButton(
                tooltip: "Rotate a quarter turn clockwise",
                icon: const Icon(Icons.rotate_90_degrees_cw),
                onPressed: () =>
                    unawaited(model.setDisplay(camera.id, display.rotated)),
              ),
              IconButton(
                tooltip: display.nativeAa
                    ? "Sharpening at native size is on"
                    : "Sharpen at native size (RCAS)",
                isSelected: display.nativeAa,
                icon: const Icon(Icons.auto_fix_high),
                onPressed: () => unawaited(
                  model.setDisplay(
                    camera.id,
                    display.copyWith(nativeAa: !display.nativeAa),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(
            children: [
              Icon(
                Icons.circle,
                size: 10,
                color: camera.isOnline ? Colors.green : Colors.grey,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  camera.name,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.titleMedium,
                ),
              ),
              Text(camera.address, style: context.textTheme.bodySmall),
              const SizedBox(width: 8),
              ValueListenableBuilder<int>(
                valueListenable: camera.framesPerSecond,
                builder: (context, fps, _) => Text("$fps FPS"),
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.all(8),
            color: Colors.black,
            child: Center(
              child: ListenableBuilder(
                listenable: _loader,
                builder: (context, _) => _preview(),
              ),
            ),
          ),
        ),
        _controls(),
      ],
    ),
  );
}
