// ignore_for_file: directives_ordering
import "dart:io";

import "package:flutter/material.dart";
import "package:url_launcher/url_launcher.dart";

import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";
import "package:rover_dashboard/services.dart";
import "package:rover_dashboard/widgets.dart";

/// A widget to display all the settings in a [ValueBuilder].
///
/// Technically this class does not need to be used with [ValueBuilder], but it provides a heading
/// and a list of children widgets to modify individual settings.
class ValueEditor<T> extends StatelessWidget {
  /// The name of the value being edited.
  final String name;

  /// Widgets to modify each individual setting.
  final List<Widget> children;

  /// Creates a widget to modify a value.
  const ValueEditor({required this.name, required this.children});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 4),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          name,
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.start,
        ),
      ),
      const SizedBox(height: 4),
      ...children,
    ],
  );
}

/// The settings page, shown as a dialog with tabs for each section.
class SettingsPage extends ReactiveWidget<SettingsBuilder> {
  @override
  SettingsBuilder createModel() => SettingsBuilder();

  @override
  Widget build(BuildContext context, SettingsBuilder model) => AlertDialog(
    title: const Text("Settings"),
    content: SizedBox(
      width: 700,
      height: 500,
      child: DefaultTabController(
        length: 8,
        child: Column(
          children: [
            const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(icon: Icon(Icons.wifi), text: "Network"),
                Tab(
                  icon: Icon(Icons.settings_input_antenna),
                  text: "Base Station",
                ),
                Tab(icon: Icon(Icons.precision_manufacturing), text: "Arm"),
                Tab(icon: Icon(Icons.science), text: "Science"),
                Tab(icon: Icon(Icons.dashboard), text: "Dashboard"),
                Tab(icon: Icon(Icons.celebration), text: "Easter Eggs"),
                Tab(icon: Icon(Icons.record_voice_over), text: "Voice"),
                Tab(icon: Icon(Icons.more_horiz), text: "Misc"),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _network(context, model),
                  _baseStation(model),
                  _arm(model),
                  _science(model),
                  _dashboard(context, model),
                  _easterEggs(model),
                  _speech(model),
                  _misc(context),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text("Cancel"),
      ),
      ElevatedButton.icon(
        onPressed: !model.isValid
            ? null
            : () async {
                await model.save();
                if (context.mounted) Navigator.of(context).pop();
              },
        label: const Text("Save"),
        icon: model.isLoading
            ? const SizedBox(
                height: 24,
                width: 24,
                child: CircularProgressIndicator(),
              )
            : const Icon(Icons.save),
      ),
    ],
  );

  Widget _network(BuildContext context, SettingsBuilder model) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      ValueEditor<NetworkSettings>(
        name: "Network settings",
        children: [
          SocketEditor(
            name: "Subsystems socket",
            model: model.network.dataSocket,
          ),
          SocketEditor(name: "Video socket", model: model.network.videoSocket),
          SocketEditor(
            name: "Autonomy socket",
            model: model.network.autonomySocket,
          ),
          SocketEditor(
            name: "Base station socket",
            model: model.network.baseSocket,
          ),
          SocketEditor(
            name: "Tank IP address",
            model: model.network.tankSocket,
            editPort: false,
          ),
          SocketEditor(
            name: "Timesync destination",
            model: model.network.timesyncSocket,
          ),
          NumberEditor(
            name: "Heartbeats per second",
            model: model.network.connectionTimeout,
          ),
          if (Platform.isWindows)
            ListTile(
              title: const Text("Open Windows network settings"),
              subtitle: const Text(
                "You may need to change these if the rover will not connect",
              ),
              trailing: const Icon(Icons.lan_outlined),
              onTap: () {
                launchUrl(Uri.parse("ms-settings:network-ethernet"));
                showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    content: const SelectableText(
                      "Click on IP Assignment, select Manual, then IPv4, then set:\n"
                      "\n- IP address: 192.168.1.10"
                      "\n- Subnet 255.255.255.0 (or Subnet length: 24)"
                      "\n- Gateway: 192.168.1.1"
                      "\n- Preferred DNS: 192.168.1.1",
                    ),
                    title: const Text("Set your IP settings"),
                    actions: [
                      TextButton(
                        child: const Text("Ok"),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    ],
  );

  Widget _baseStation(SettingsBuilder model) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      ValueEditor<BaseStationSettings>(
        name: "Base Station settings",
        children: [
          NumberEditor(name: "Latitude", model: model.baseStation.latitude),
          NumberEditor(name: "Longitude", model: model.baseStation.longitude),
          NumberEditor(name: "Altitude (m)", model: model.baseStation.altitude),
          NumberEditor(
            name: "Angle Tolerance",
            subtitle: "The angle threshold for the antenna facing the rover",
            model: model.baseStation.angleTolerance,
          ),
        ],
      ),
    ],
  );

  Widget _arm(SettingsBuilder model) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      ValueEditor<ArmSettings>(
        name: "Arm settings",
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              "Speeds and accelerations are in electrical RPM. Gear ratio is the number of motor "
              "turns per joint turn, and pole pairs is a property of each motor: 21 for the "
              "AKH70-48 and 14 for the AK45-36 and AK40-10.",
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              "Link lengths are measured in meters and set the size of the arm "
              "drawn on the arm page and the reach of its inverse kinematics. "
              "The two bars pin to the rigid coupler bar; the next arm bar is "
              "mounted on the coupler's front pin, parallel to it. The lower "
              "motor sits on a link that pivots at the base, so its bar's pivot "
              "moves with it.",
            ),
          ),
          NumberEditor(name: "Four-bar bar length (m)", model: model.arm.upperArmLength),
          NumberEditor(name: "Base pin spacing (m)", model: model.arm.baseOffset),
          NumberEditor(name: "Lower motor mount length (m)", model: model.arm.motorMountLength),
          NumberEditor(name: "Coupler bar length (m)", model: model.arm.bracketLength),
          NumberEditor(name: "Coupler to wrist (m)", model: model.arm.forearmLength),
          NumberEditor(name: "Gripper length (m)", model: model.arm.gripperLength),
          NumberEditor(name: "Swivel increment (radians/tick)", model: model.arm.swivel),
          NumberEditor(name: "Swivel speed (ERPM)", model: model.arm.swivelSpeedErpm),
          NumberEditor(name: "Swivel acceleration (ERPM/s)", model: model.arm.swivelAccelerationErpm),
          NumberEditor(name: "Swivel gear ratio", model: model.arm.swivelGearRatio),
          NumberEditor(name: "Swivel pole pairs", model: model.arm.swivelPolePairs),
          NumberEditor(name: "Shoulder increment", model: model.arm.shoulder),
          NumberEditor(name: "Shoulder speed (ERPM)", model: model.arm.shoulderSpeedErpm),
          NumberEditor(name: "Shoulder acceleration (ERPM/s)", model: model.arm.shoulderAccelerationErpm),
          NumberEditor(name: "Shoulder gear ratio", model: model.arm.shoulderGearRatio),
          NumberEditor(name: "Shoulder pole pairs", model: model.arm.shoulderPolePairs),
          NumberEditor(name: "Elbow increment", model: model.arm.elbow),
          NumberEditor(name: "Elbow speed (ERPM)", model: model.arm.elbowSpeedErpm),
          NumberEditor(name: "Elbow acceleration (ERPM/s)", model: model.arm.elbowAccelerationErpm),
          NumberEditor(name: "Elbow gear ratio", model: model.arm.elbowGearRatio),
          NumberEditor(name: "Elbow pole pairs", model: model.arm.elbowPolePairs),
          NumberEditor(name: "Arm roll increment", model: model.arm.armRoll),
          NumberEditor(name: "Arm roll speed (ERPM)", model: model.arm.armRollSpeedErpm),
          NumberEditor(name: "Arm roll acceleration (ERPM/s)", model: model.arm.armRollAccelerationErpm),
          NumberEditor(name: "Arm roll gear ratio", model: model.arm.armRollGearRatio),
          NumberEditor(name: "Arm roll pole pairs", model: model.arm.armRollPolePairs),
          NumberEditor(name: "Wrist pitch increment", model: model.arm.lift),
          NumberEditor(name: "Wrist pitch speed (ERPM)", model: model.arm.liftSpeedErpm),
          NumberEditor(name: "Wrist pitch acceleration (ERPM/s)", model: model.arm.liftAccelerationErpm),
          NumberEditor(name: "Wrist pitch gear ratio", model: model.arm.liftGearRatio),
          NumberEditor(name: "Wrist pitch pole pairs", model: model.arm.liftPolePairs),
          NumberEditor(name: "Wrist roll increment", model: model.arm.wristRoll),
          NumberEditor(name: "Wrist roll speed (ERPM)", model: model.arm.wristRollSpeedErpm),
          NumberEditor(name: "Wrist roll acceleration (ERPM/s)", model: model.arm.wristRollAccelerationErpm),
          NumberEditor(name: "Wrist roll gear ratio", model: model.arm.wristRollGearRatio),
          NumberEditor(name: "Wrist roll pole pairs", model: model.arm.wristRollPolePairs),
          NumberEditor(name: "Pinch increment", model: model.arm.pinch),
          NumberEditor(name: "Pinch speed (ERPM)", model: model.arm.pinchSpeedErpm),
          NumberEditor(name: "Pinch acceleration (ERPM/s)", model: model.arm.pinchAccelerationErpm),
          NumberEditor(name: "Pinch gear ratio", model: model.arm.pinchGearRatio),
          NumberEditor(name: "Pinch pole pairs", model: model.arm.pinchPolePairs),
        ],
      ),
    ],
  );

  Widget _science(SettingsBuilder model) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      ValueEditor<ScienceSettings>(
        name: "Science settings",
        children: [
          NumberEditor(
            name: "Number of samples",
            model: model.science.numSamples,
          ),
          SwitchListTile(
            title: const Text("Scrollable graphs"),
            subtitle: const Text(
              "Graphs can either be forced to fit the page or allowed to scroll\nMight be inconvenient for desktop users",
            ),
            value: model.science.scrollableGraphs,
            onChanged: model.science.updateScrollableGraphs,
          ),
        ],
      ),
    ],
  );

  Widget _dashboard(BuildContext context, SettingsBuilder model) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      ValueEditor<DashboardSettings>(
        name: "Dashboard Settings",
        children: [
          NumberEditor(
            name: "Frames per second",
            subtitle:
                "This does not affect the rover's cameras. Useful for limiting the CPU of the dashboard",
            model: model.dashboard.fps,
          ),
          NumberEditor(
            name: "Block size",
            subtitle: "The precision of the GPS grid in meters",
            model: model.dashboard.blockSize,
          ),
          SwitchListTile(
            title: const Text("Split camera controls"),
            subtitle: const Text(
              "If enabled, cameras can only be controlled by a separate operator",
            ),
            value: model.dashboard.splitCameras,
            onChanged: model.dashboard.updateCameras,
          ),
          SwitchListTile(
            title: const Text("Prefer tank controls"),
            subtitle: const Text(
              "Default to tank controls instead of modern drive controls",
            ),
            value: model.dashboard.preferTankControls,
            onChanged: model.dashboard.updateTank,
          ),
          NumberEditor(
            name: "Drive Rate Limit",
            subtitle:
                "The maximum acceleration of the drive (joystick input per second)",
            model: model.dashboard.driveRateLimit,
          ),
          NumberEditor(
            name: "Throttle Rate Limit",
            subtitle:
                "The maximum acceleration of the drive throttle (input per second)",
            model: model.dashboard.throttleRateLimit,
          ),
          SwitchListTile(
            title: const Text("Require version checking"),
            subtitle: const Text("Default to version checking on"),
            value: model.dashboard.versionChecking,
            onChanged: model.dashboard.updateVersionChecking,
          ),
          Row(
            children: [
              const SizedBox(
                width: 200,
                child: ListTile(title: Text("Theme mode")),
              ),
              const Spacer(),
              DropdownMenu<ThemeMode>(
                initialSelection: model.dashboard.themeMode,
                onSelected: model.dashboard.updateThemeMode,
                dropdownMenuEntries: [
                  for (final value in ThemeMode.values)
                    DropdownMenuEntry<ThemeMode>(
                      value: value,
                      label: value.humanName,
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );

  Widget _easterEggs(SettingsBuilder model) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      ValueEditor<EasterEggsSettings>(
        name: "Easter eggs",
        children: [
          SwitchListTile(
            title: const Text("Enable SEGA Intro"),
            value: model.easterEggs.segaIntro,
            onChanged: model.easterEggs.updateSegaIntro,
          ),
          // Disabled because the sound is horrible. Please find a better sound :)
          // SwitchListTile(
          //   title: const Text("Enable SEGA sound"),
          //   subtitle: const Text('Says "Binghamton" in the SEGA style'),
          //   value: model.easterEggs.segaSound,
          //   onChanged: model.easterEggs.segaIntro ? model.easterEggs.updateSegaSound : null,
          // ),
          SwitchListTile(
            title: const Text("Enable Clippy"),
            value: model.easterEggs.enableClippy,
            onChanged: model.easterEggs.updateClippy,
          ),
          SwitchListTile(
            title: const Text("Bad Apple in the Map"),
            value: model.easterEggs.badApple,
            onChanged: model.easterEggs.updateBadApple,
          ),
          SwitchListTile(
            title: const Text("DVD Logo Animation in Screensaver"),
            value: model.easterEggs.dvdLogoAnimation,
            onChanged: model.easterEggs.updateDvdLogoAnimation,
          ),
        ],
      ),
    ],
  );

  Widget _speech(SettingsBuilder model) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      ValueEditor<SpeechSettings>(
        name: "Voice assistant",
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              "Speech runs on a local mlx-audio server. Start it with "
              "`mlx_audio.server --host 127.0.0.1 --port 8000`; the first "
              "request downloads the Parakeet and Qwen3-TTS models. Say the "
              "wake word followed by a request, such as \"hey burt, show the "
              "map\". See docs/speech.md for setup details.",
            ),
          ),
          SwitchListTile(
            title: const Text("Listen for the wake word"),
            subtitle: const Text(
              "Opens the microphone when the AI assistant page starts",
            ),
            value: model.speech.enabled,
            onChanged: model.speech.updateEnabled,
          ),
          SwitchListTile(
            title: const Text("Speak replies with Qwen TTS"),
            subtitle: const Text(
              "Reads each assistant reply aloud using the configured voice",
            ),
            value: model.speech.speakReplies,
            onChanged: model.speech.updateSpeakReplies,
          ),
          TextEditor(
            name: "Wake word",
            subtitle: "The phrase that starts a spoken request",
            model: model.speech.wakeWord,
          ),
          TextEditor(
            name: "Speech server URL",
            subtitle: "The local mlx-audio server",
            model: model.speech.serverUrl,
          ),
          TextEditor(
            name: "Parakeet model",
            subtitle: "The NVIDIA ASR model used for transcription",
            model: model.speech.transcriptionModel,
          ),
          TextEditor(
            name: "Qwen TTS model",
            subtitle: "The model used to speak the assistant's replies",
            model: model.speech.speechModel,
          ),
          TextEditor(
            name: "Qwen voice",
            subtitle: "A built-in Qwen3-TTS voice, such as Vivian or Ryan",
            model: model.speech.voice,
          ),
        ],
      ),
    ],
  );

  Widget _misc(BuildContext context) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      Text("Misc", style: Theme.of(context).textTheme.titleLarge),
      ListTile(
        title: const Text("Open session output"),
        subtitle: const Text("Opens all files created by this session"),
        trailing: const Icon(Icons.folder_open),
        onTap: () => launchUrl(services.files.loggingDir.uri),
      ),
      ListTile(
        title: const Text("Open the output folder"),
        subtitle: const Text("Contains logs, screenshots, and settings"),
        trailing: const Icon(Icons.folder_open),
        onTap: () => launchUrl(services.files.outputDir.uri),
      ),
      ListTile(
        title: const Text("Set a timer"),
        subtitle: const Text("Shows a timer for the current mission"),
        trailing: const Icon(Icons.alarm),
        onTap: () =>
            showDialog<void>(context: context, builder: (_) => TimerEditor()),
      ),
      ListTile(
        title: const Text("About"),
        subtitle: const Text("Show contributor and version information"),
        trailing: const Icon(Icons.info_outline),
        onTap: () => showAboutDialog(
          context: context,
          applicationName: "Binghamton University Rover Team Dashboard",
          applicationVersion: models.home.version,
          applicationIcon: Image.asset("assets/logo.png", scale: 4),
          applicationLegalese: [
            "Firmware versions:",
            for (final metrics in models.rover.metrics.allMetrics)
              "  ${metrics.name}: Supports ${metrics.supportedVersion.format()}. Rover: ${metrics.version.format()}",
          ].join("\n"),
          children: [
            const SizedBox(height: 24),
            Center(
              child: TextButton(
                onPressed: () => launchUrl(
                  Uri.parse(
                    "https://github.com/BinghamtonRover/Dashboard/graphs/contributors",
                  ),
                ),
                child: const Text("Click to see contributions"),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
