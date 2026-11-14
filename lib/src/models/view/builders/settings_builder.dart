import "package:collection/collection.dart";
import "package:flutter/material.dart";
import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/models.dart";

/// A [ValueBuilder] that modifies a [SocketInfo].
class SocketBuilder extends ValueBuilder<SocketInfo> {
	/// The builder for the IP address.
	final AddressBuilder address;

	/// The builder for the port number.
	final NumberBuilder<int> port;

	/// Creates a view model to modify the given [SocketInfo].
	SocketBuilder(SocketInfo initial) :
		address = AddressBuilder(initial.address),
		port = NumberBuilder<int>(initial.port)
	{
		address.addListener(notifyListeners);
		port.addListener(notifyListeners);
	}

	@override
	bool get isValid => address.isValid && port.isValid;

	@override
	SocketInfo get value => SocketInfo(address: address.value, port: port.value);
}

/// A [ValueBuilder] representing a [NetworkSettings].
class NetworkSettingsBuilder extends ValueBuilder<NetworkSettings> {
	/// The view model representing the [SocketInfo] for the subsystems program.
	final SocketBuilder dataSocket;

	/// The view model representing the [SocketInfo] for the video program.
	final SocketBuilder videoSocket;

	/// The view model representing the [SocketInfo] for the autonomy program.
	final SocketBuilder autonomySocket;

	/// The view model representing the [SocketInfo] for the timesync server.
	final SocketBuilder timesyncSocket;

	/// The view model representing the [SocketInfo] for the tank.
	///
	/// Since the tank runs multiple programs, the port is discarded and only the address is used.
	final SocketBuilder tankSocket;

  /// The view model representing the [SocketInfo] for the base station program.
  final SocketBuilder baseSocket;

  /// The view model for [NetworkSettings.connectionTimeout].
  final NumberBuilder<double> connectionTimeout;

	@override
  List<SocketBuilder> get otherBuilders => [
    dataSocket,
    videoSocket,
    autonomySocket,
    timesyncSocket,
    tankSocket,
  ];

	/// Creates the view model based on the current [Settings].
	NetworkSettingsBuilder(NetworkSettings initial) :
		dataSocket = SocketBuilder(initial.subsystemsSocket),
		videoSocket = SocketBuilder(initial.videoSocket),
		autonomySocket = SocketBuilder(initial.autonomySocket),
    timesyncSocket = SocketBuilder(initial.timesyncSocket),
		tankSocket = SocketBuilder(initial.tankSocket),
    baseSocket = SocketBuilder(initial.baseSocket),
    connectionTimeout = NumberBuilder<double>(initial.connectionTimeout, min: 0);

	@override
	bool get isValid => dataSocket.isValid
		&& videoSocket.isValid
		&& autonomySocket.isValid
		&& tankSocket.isValid
    && baseSocket.isValid
    && timesyncSocket.isValid;

	@override
	NetworkSettings get value => NetworkSettings(
		subsystemsSocket: dataSocket.value,
		videoSocket: videoSocket.value,
		autonomySocket: autonomySocket.value,
    timesyncSocket: timesyncSocket.value,
		tankSocket: tankSocket.value,
    baseSocket: baseSocket.value,
		connectionTimeout: connectionTimeout.value,
	);
}

/// A [ValueBuilder] representing a [BaseStationSettings]
class BaseStationSettingsBuilder extends ValueBuilder<BaseStationSettings> {
  /// The view model for [BaseStationSettings.latitude].
  final NumberBuilder<double> latitude;

  /// The view model for [BaseStationSettings.longitude].
  final NumberBuilder<double> longitude;

  /// The view model for [BaseStationSettings.altitude].
  final NumberBuilder<double> altitude;

  /// The view model for [BaseStationSettings.angleTolerance].
  final NumberBuilder<double> angleTolerance;

  /// Modifies the given [BaseStationSettings]
  BaseStationSettingsBuilder(BaseStationSettings original)
      : latitude = NumberBuilder(original.latitude),
        longitude = NumberBuilder(original.longitude),
        altitude = NumberBuilder(original.altitude),
        angleTolerance = NumberBuilder(original.angleTolerance) {
    latitude.addListener(notifyListeners);
    longitude.addListener(notifyListeners);
    altitude.addListener(notifyListeners);
    angleTolerance.addListener(notifyListeners);
  }

  @override
  bool get isValid =>
      latitude.isValid &&
      longitude.isValid &&
      altitude.isValid &&
      angleTolerance.isValid;

  @override
  BaseStationSettings get value => BaseStationSettings(
        latitude: latitude.value,
        longitude: longitude.value,
        altitude: altitude.value,
        angleTolerance: angleTolerance.value,
      );
}

/// A [ValueBuilder] representing an [ArmSettings].
class ArmSettingsBuilder extends ValueBuilder<ArmSettings> {
  /// The view model for [ArmSettings.upperArmLength].
  final NumberBuilder<double> upperArmLength;

  /// The view model for [ArmSettings.forearmLength].
  final NumberBuilder<double> forearmLength;

  /// The view model for [ArmSettings.gripperLength].
  final NumberBuilder<double> gripperLength;

  /// The view model for [ArmSettings.bracketLength].
  final NumberBuilder<double> bracketLength;

  /// The view model for [ArmSettings.baseOffset].
  final NumberBuilder<double> baseOffset;

  /// The view model for [ArmSettings.motorMountLength].
  final NumberBuilder<double> motorMountLength;

  /// The view model for [ArmSettings.swivelSpeedErpm].
  final NumberBuilder<double> swivelSpeedErpm;

  /// The view model for [ArmSettings.swivelAccelerationErpm].
  final NumberBuilder<double> swivelAccelerationErpm;

  /// The view model for [ArmSettings.swivelGearRatio].
  final NumberBuilder<double> swivelGearRatio;

  /// The view model for [ArmSettings.swivelPolePairs].
  final NumberBuilder<double> swivelPolePairs;

  /// The view model for [ArmSettings.shoulderSpeedErpm].
  final NumberBuilder<double> shoulderSpeedErpm;

  /// The view model for [ArmSettings.shoulderAccelerationErpm].
  final NumberBuilder<double> shoulderAccelerationErpm;

  /// The view model for [ArmSettings.shoulderGearRatio].
  final NumberBuilder<double> shoulderGearRatio;

  /// The view model for [ArmSettings.shoulderPolePairs].
  final NumberBuilder<double> shoulderPolePairs;

  /// The view model for [ArmSettings.elbowSpeedErpm].
  final NumberBuilder<double> elbowSpeedErpm;

  /// The view model for [ArmSettings.elbowAccelerationErpm].
  final NumberBuilder<double> elbowAccelerationErpm;

  /// The view model for [ArmSettings.elbowGearRatio].
  final NumberBuilder<double> elbowGearRatio;

  /// The view model for [ArmSettings.elbowPolePairs].
  final NumberBuilder<double> elbowPolePairs;

  /// The view model for [ArmSettings.armRollSpeedErpm].
  final NumberBuilder<double> armRollSpeedErpm;

  /// The view model for [ArmSettings.armRollAccelerationErpm].
  final NumberBuilder<double> armRollAccelerationErpm;

  /// The view model for [ArmSettings.armRollGearRatio].
  final NumberBuilder<double> armRollGearRatio;

  /// The view model for [ArmSettings.armRollPolePairs].
  final NumberBuilder<double> armRollPolePairs;

  /// The view model for [ArmSettings.liftSpeedErpm].
  final NumberBuilder<double> liftSpeedErpm;

  /// The view model for [ArmSettings.liftAccelerationErpm].
  final NumberBuilder<double> liftAccelerationErpm;

  /// The view model for [ArmSettings.liftGearRatio].
  final NumberBuilder<double> liftGearRatio;

  /// The view model for [ArmSettings.liftPolePairs].
  final NumberBuilder<double> liftPolePairs;

  /// The view model for [ArmSettings.wristRollSpeedErpm].
  final NumberBuilder<double> wristRollSpeedErpm;

  /// The view model for [ArmSettings.wristRollAccelerationErpm].
  final NumberBuilder<double> wristRollAccelerationErpm;

  /// The view model for [ArmSettings.wristRollGearRatio].
  final NumberBuilder<double> wristRollGearRatio;

  /// The view model for [ArmSettings.wristRollPolePairs].
  final NumberBuilder<double> wristRollPolePairs;

  /// The view model for [ArmSettings.pinchSpeedErpm].
  final NumberBuilder<double> pinchSpeedErpm;

  /// The view model for [ArmSettings.pinchAccelerationErpm].
  final NumberBuilder<double> pinchAccelerationErpm;

  /// The view model for [ArmSettings.pinchGearRatio].
  final NumberBuilder<double> pinchGearRatio;

  /// The view model for [ArmSettings.pinchPolePairs].
  final NumberBuilder<double> pinchPolePairs;

  /// The view model for [ArmSettings.swivel].
  final NumberBuilder<double> swivel;

  /// The view model for [ArmSettings.shoulder].
  final NumberBuilder<double> shoulder;

  /// The view model for [ArmSettings.elbow].
  final NumberBuilder<double> elbow;

  /// The view model for [ArmSettings.lift].
  final NumberBuilder<double> lift;

  /// The view model for [ArmSettings.pinch].
  final NumberBuilder<double> pinch;

  /// The view model for [ArmSettings.wristRoll].
  final NumberBuilder<double> wristRoll;

  /// The view model for [ArmSettings.armRoll].
  final NumberBuilder<double> armRoll;

  /// The view model for [ArmSettings.ikIncrement].
  final NumberBuilder<double> ik;

  /// Whether to use manual control or IK.
  bool useIK;

  /// Modifies the given [ArmSettings].
  ArmSettingsBuilder(ArmSettings initial)
    : upperArmLength = NumberBuilder(initial.upperArmLength),
      forearmLength = NumberBuilder(initial.forearmLength),
      gripperLength = NumberBuilder(initial.gripperLength),
      bracketLength = NumberBuilder(initial.bracketLength),
      baseOffset = NumberBuilder(initial.baseOffset),
      motorMountLength = NumberBuilder(initial.motorMountLength),
      swivelSpeedErpm = NumberBuilder(initial.swivelSpeedErpm),
      swivelAccelerationErpm = NumberBuilder(initial.swivelAccelerationErpm),
      swivelGearRatio = NumberBuilder(initial.swivelGearRatio),
      swivelPolePairs = NumberBuilder(initial.swivelPolePairs),
      shoulderSpeedErpm = NumberBuilder(initial.shoulderSpeedErpm),
      shoulderAccelerationErpm = NumberBuilder(initial.shoulderAccelerationErpm),
      shoulderGearRatio = NumberBuilder(initial.shoulderGearRatio),
      shoulderPolePairs = NumberBuilder(initial.shoulderPolePairs),
      elbowSpeedErpm = NumberBuilder(initial.elbowSpeedErpm),
      elbowAccelerationErpm = NumberBuilder(initial.elbowAccelerationErpm),
      elbowGearRatio = NumberBuilder(initial.elbowGearRatio),
      elbowPolePairs = NumberBuilder(initial.elbowPolePairs),
      armRollSpeedErpm = NumberBuilder(initial.armRollSpeedErpm),
      armRollAccelerationErpm = NumberBuilder(initial.armRollAccelerationErpm),
      armRollGearRatio = NumberBuilder(initial.armRollGearRatio),
      armRollPolePairs = NumberBuilder(initial.armRollPolePairs),
      liftSpeedErpm = NumberBuilder(initial.liftSpeedErpm),
      liftAccelerationErpm = NumberBuilder(initial.liftAccelerationErpm),
      liftGearRatio = NumberBuilder(initial.liftGearRatio),
      liftPolePairs = NumberBuilder(initial.liftPolePairs),
      wristRollSpeedErpm = NumberBuilder(initial.wristRollSpeedErpm),
      wristRollAccelerationErpm = NumberBuilder(initial.wristRollAccelerationErpm),
      wristRollGearRatio = NumberBuilder(initial.wristRollGearRatio),
      wristRollPolePairs = NumberBuilder(initial.wristRollPolePairs),
      pinchSpeedErpm = NumberBuilder(initial.pinchSpeedErpm),
      pinchAccelerationErpm = NumberBuilder(initial.pinchAccelerationErpm),
      pinchGearRatio = NumberBuilder(initial.pinchGearRatio),
      pinchPolePairs = NumberBuilder(initial.pinchPolePairs),
      swivel = NumberBuilder(initial.swivel),
      shoulder = NumberBuilder(initial.shoulder),
      elbow = NumberBuilder(initial.elbow),
      lift = NumberBuilder(initial.lift),
      armRoll = NumberBuilder(initial.armRoll),
      wristRoll = NumberBuilder(initial.wristRoll),
      pinch = NumberBuilder(initial.pinch),
      ik = NumberBuilder(initial.ikIncrement),
      useIK = initial.useIK {
    upperArmLength.addListener(notifyListeners);
    forearmLength.addListener(notifyListeners);
    gripperLength.addListener(notifyListeners);
    bracketLength.addListener(notifyListeners);
    baseOffset.addListener(notifyListeners);
    motorMountLength.addListener(notifyListeners);
    swivelSpeedErpm.addListener(notifyListeners);
    swivelAccelerationErpm.addListener(notifyListeners);
    swivelGearRatio.addListener(notifyListeners);
    swivelPolePairs.addListener(notifyListeners);
    shoulderSpeedErpm.addListener(notifyListeners);
    shoulderAccelerationErpm.addListener(notifyListeners);
    shoulderGearRatio.addListener(notifyListeners);
    shoulderPolePairs.addListener(notifyListeners);
    elbowSpeedErpm.addListener(notifyListeners);
    elbowAccelerationErpm.addListener(notifyListeners);
    elbowGearRatio.addListener(notifyListeners);
    elbowPolePairs.addListener(notifyListeners);
    armRollSpeedErpm.addListener(notifyListeners);
    armRollAccelerationErpm.addListener(notifyListeners);
    armRollGearRatio.addListener(notifyListeners);
    armRollPolePairs.addListener(notifyListeners);
    liftSpeedErpm.addListener(notifyListeners);
    liftAccelerationErpm.addListener(notifyListeners);
    liftGearRatio.addListener(notifyListeners);
    liftPolePairs.addListener(notifyListeners);
    wristRollSpeedErpm.addListener(notifyListeners);
    wristRollAccelerationErpm.addListener(notifyListeners);
    wristRollGearRatio.addListener(notifyListeners);
    wristRollPolePairs.addListener(notifyListeners);
    pinchSpeedErpm.addListener(notifyListeners);
    pinchAccelerationErpm.addListener(notifyListeners);
    pinchGearRatio.addListener(notifyListeners);
    pinchPolePairs.addListener(notifyListeners);
    swivel.addListener(notifyListeners);
    shoulder.addListener(notifyListeners);
    elbow.addListener(notifyListeners);
    lift.addListener(notifyListeners);
    armRoll.addListener(notifyListeners);
    wristRoll.addListener(notifyListeners);
    pinch.addListener(notifyListeners);
    ik.addListener(notifyListeners);
  }

  /// Whether every joint speed and acceleration is a positive, finite number.
  bool get _jointLimitsAreValid => [
    swivelSpeedErpm,
    swivelAccelerationErpm,
    shoulderSpeedErpm,
    shoulderAccelerationErpm,
    elbowSpeedErpm,
    elbowAccelerationErpm,
    armRollSpeedErpm,
    armRollAccelerationErpm,
    liftSpeedErpm,
    liftAccelerationErpm,
    wristRollSpeedErpm,
    wristRollAccelerationErpm,
    pinchSpeedErpm,
    pinchAccelerationErpm,
  ].every((limit) => limit.isValid && limit.value.isFinite && limit.value >= 0);

  /// Whether every link length is a positive, finite number.
  bool get _linkLengthsAreValid => [
    upperArmLength,
    forearmLength,
    gripperLength,
    bracketLength,
    baseOffset,
    motorMountLength,
  ].every((length) => length.isValid && length.value.isFinite && length.value > 0);

  /// Whether every gear ratio and pole-pair count is a usable, positive number.
  bool get _gearRatiosAreValid => [
    swivelGearRatio,
    shoulderGearRatio,
    elbowGearRatio,
    armRollGearRatio,
    liftGearRatio,
    wristRollGearRatio,
    pinchGearRatio,
    swivelPolePairs,
    shoulderPolePairs,
    elbowPolePairs,
    armRollPolePairs,
    liftPolePairs,
    wristRollPolePairs,
    pinchPolePairs,
  ].every((ratio) => ratio.isValid && ratio.value.isFinite && ratio.value > 0);

  @override
  bool get isValid =>
      _linkLengthsAreValid &&
      _jointLimitsAreValid &&
      _gearRatiosAreValid &&
      swivel.isValid &&
      shoulder.isValid &&
      elbow.isValid &&
      lift.isValid &&
      wristRoll.isValid &&
      pinch.isValid &&
      ik.isValid;

  /// Updates the [useIK] variable.
  // ignore: avoid_positional_boolean_parameters
  void updateIK(bool input) {
    useIK = input;
    notifyListeners();
  }

  @override
  ArmSettings get value => ArmSettings(
    upperArmLength: upperArmLength.value,
    forearmLength: forearmLength.value,
    gripperLength: gripperLength.value,
    bracketLength: bracketLength.value,
    baseOffset: baseOffset.value,
    motorMountLength: motorMountLength.value,
    swivelSpeedErpm: swivelSpeedErpm.value,
    swivelAccelerationErpm: swivelAccelerationErpm.value,
    swivelGearRatio: swivelGearRatio.value,
    swivelPolePairs: swivelPolePairs.value,
    shoulderSpeedErpm: shoulderSpeedErpm.value,
    shoulderAccelerationErpm: shoulderAccelerationErpm.value,
    shoulderGearRatio: shoulderGearRatio.value,
    shoulderPolePairs: shoulderPolePairs.value,
    elbowSpeedErpm: elbowSpeedErpm.value,
    elbowAccelerationErpm: elbowAccelerationErpm.value,
    elbowGearRatio: elbowGearRatio.value,
    elbowPolePairs: elbowPolePairs.value,
    armRollSpeedErpm: armRollSpeedErpm.value,
    armRollAccelerationErpm: armRollAccelerationErpm.value,
    armRollGearRatio: armRollGearRatio.value,
    armRollPolePairs: armRollPolePairs.value,
    liftSpeedErpm: liftSpeedErpm.value,
    liftAccelerationErpm: liftAccelerationErpm.value,
    liftGearRatio: liftGearRatio.value,
    liftPolePairs: liftPolePairs.value,
    wristRollSpeedErpm: wristRollSpeedErpm.value,
    wristRollAccelerationErpm: wristRollAccelerationErpm.value,
    wristRollGearRatio: wristRollGearRatio.value,
    wristRollPolePairs: wristRollPolePairs.value,
    pinchSpeedErpm: pinchSpeedErpm.value,
    pinchAccelerationErpm: pinchAccelerationErpm.value,
    pinchGearRatio: pinchGearRatio.value,
    pinchPolePairs: pinchPolePairs.value,
    shoulder: shoulder.value,
    elbow: elbow.value,
    swivel: swivel.value,
    pinch: pinch.value,
    lift: lift.value,
    armRoll: armRoll.value,
    wristRoll: wristRoll.value,
    ikIncrement: ik.value,
    useIK: useIK,
  );
}

/// A [ValueBuilder] that modifies a [ScienceSettings].
class ScienceSettingsBuilder extends ValueBuilder<ScienceSettings> {
	/// Whether the graphs can scrolls. See [ScienceSettings.scrollableGraphs].
	bool scrollableGraphs;

	/// The number of samples collected. See [ScienceSettings.numSamples].
	NumberBuilder<int> numSamples;

	/// Modifies the given [ScienceSettings].
	ScienceSettingsBuilder(ScienceSettings initial) :
		numSamples = NumberBuilder(initial.numSamples),
		scrollableGraphs = initial.scrollableGraphs;

	@override
	bool get isValid => numSamples.isValid;

	@override
	ScienceSettings get value => ScienceSettings(
		scrollableGraphs: scrollableGraphs,
		numSamples: numSamples.value,
	);

	/// Modifies [scrollableGraphs].
	void updateScrollableGraphs(bool input) {  // ignore: avoid_positional_boolean_parameters
		scrollableGraphs = input;
		notifyListeners();
	}
}

/// A [ValueBuilder] that modifies a [DashboardSettings].
class DashboardSettingsBuilder extends ValueBuilder<DashboardSettings> {
  /// The builder for the FPS count.
	final NumberBuilder<int> fps;

  /// The precision of the GPS grid. See [DashboardSettings.mapBlockSize].
	final NumberBuilder<double> blockSize;

  /// How the Dashboard should split when only two views are present.
  SplitMode splitMode;

  /// The theme of the Dashboard. See [DashboardSettings.themeMode].
  ThemeMode themeMode;

  /// Whether to split cameras into their own controls. See [DashboardSettings.splitCameras].
  bool splitCameras;

  /// Whether to default to tank controls. See [DashboardSettings.preferTankControls].
  bool preferTankControls;

  /// The maximum rate of change to apply to the drive joystick inputs. See [DashboardSettings.driveRateLimit]
  NumberBuilder<double> driveRateLimit;

  /// The maximum rate of change to apply to the drive throttle. See [DashboardSettings.throttleRateLimit]
  NumberBuilder<double> throttleRateLimit;

  /// Whether to use version checking. See [DashboardSettings.versionChecking].
  bool versionChecking;

  /// Builder for the presets.
  List<ViewPreset> preset;

  /// The default preset to load on startup
  String? defaultPreset;

	/// Modifies the given [DashboardSettings].
  DashboardSettingsBuilder(DashboardSettings initial) :
		fps = NumberBuilder(initial.maxFps),
		blockSize = NumberBuilder(initial.mapBlockSize),
    splitMode = initial.splitMode,
    splitCameras = initial.splitCameras,
    preferTankControls = initial.preferTankControls,
    driveRateLimit = NumberBuilder(initial.driveRateLimit),
    throttleRateLimit = NumberBuilder(initial.throttleRateLimit),
    versionChecking = initial.versionChecking,
    themeMode = initial.themeMode,
    preset = initial.presets,
    defaultPreset = initial.defaultPreset;

  @override
  bool get isValid => fps.isValid && blockSize.isValid;

  @override
  DashboardSettings get value => DashboardSettings(
    maxFps: fps.value,
    mapBlockSize: blockSize.value,
    splitMode: splitMode,
    themeMode: themeMode,
    splitCameras: splitCameras,
    preferTankControls: preferTankControls,
    driveRateLimit: driveRateLimit.value,
    throttleRateLimit: throttleRateLimit.value,
    versionChecking: versionChecking,
    presets: preset,
    defaultPreset: defaultPreset,
  );

  /// Updates the [themeMode].
  void updateThemeMode(ThemeMode? input) {
    if (input == null) return;
    themeMode = input;
    notifyListeners();
  }

  /// Updates [splitCameras].
  void updateCameras(bool? input) {  // ignore: avoid_positional_boolean_parameters
    if (input == null) return;
    splitCameras = input;
    notifyListeners();
  }

  /// Updates [preferTankControls].
  void updateTank(bool? input) {  // ignore: avoid_positional_boolean_parameters
    if (input == null) return;
    preferTankControls = input;
    notifyListeners();
  }

  /// Updates [driveRateLimit]
  void updateSlewRateLimit(double? input) {
    if (input == null) return;
    driveRateLimit.value = input;
    notifyListeners();
  }

  /// Updates [versionChecking].
  void updateVersionChecking(bool? input){ // ignore: avoid_positional_boolean_parameters
    if (input == null) return;
    versionChecking = input;
    notifyListeners();
  }
}

/// A [ValueBuilder] that modifies a [SpeechSettings].
class SpeechSettingsBuilder extends ValueBuilder<SpeechSettings> {
  /// Whether the assistant listens for the wake word when it opens.
  bool enabled;

  /// Whether the assistant reads its replies aloud.
  bool speakReplies;

  /// The phrase that starts a spoken command.
  final StringBuilder wakeWord;

  /// The address of the local mlx-audio server.
  final StringBuilder serverUrl;

  /// The Parakeet model used for transcription.
  final StringBuilder transcriptionModel;

  /// The Qwen3-TTS model used for replies.
  final StringBuilder speechModel;

  /// The Qwen3-TTS voice used for replies.
  final StringBuilder voice;

  /// Fills in the fields with the given [initial] settings.
  SpeechSettingsBuilder(SpeechSettings initial)
      : enabled = initial.enabled,
        speakReplies = initial.speakReplies,
        wakeWord = StringBuilder(initial.wakeWord),
        serverUrl = StringBuilder(
          initial.serverUrl,
          validate: (input) {
            final uri = Uri.tryParse(input);
            if (uri == null ||
                !(uri.isScheme("http") || uri.isScheme("https")) ||
                uri.host.isEmpty) {
              return "Enter an http:// or https:// URL";
            }
            return null;
          },
        ),
        transcriptionModel = StringBuilder(initial.transcriptionModel),
        speechModel = StringBuilder(initial.speechModel),
        voice = StringBuilder(initial.voice) {
    wakeWord.addListener(notifyListeners);
    serverUrl.addListener(notifyListeners);
    transcriptionModel.addListener(notifyListeners);
    speechModel.addListener(notifyListeners);
    voice.addListener(notifyListeners);
  }

  @override
  bool get isValid =>
      wakeWord.isValid &&
      serverUrl.isValid &&
      transcriptionModel.isValid &&
      speechModel.isValid &&
      voice.isValid;

  @override
  SpeechSettings get value => SpeechSettings(
    enabled: enabled,
    speakReplies: speakReplies,
    wakeWord: wakeWord.value,
    serverUrl: serverUrl.value,
    transcriptionModel: transcriptionModel.value,
    speechModel: speechModel.value,
    voice: voice.value,
  );

  /// Updates whether the assistant listens when it opens.
  void updateEnabled(bool input) {  // ignore: avoid_positional_boolean_parameters
    enabled = input;
    notifyListeners();
  }

  /// Updates whether the assistant reads replies aloud.
  void updateSpeakReplies(bool input) {  // ignore: avoid_positional_boolean_parameters
    speakReplies = input;
    notifyListeners();
  }
}

/// A [ValueBuilder] that modifies an [EasterEggsSettings].
class EasterEggsSettingsBuilder extends ValueBuilder<EasterEggsSettings> {
	/// Whether to show a SEGA intro. See [EasterEggsSettings.segaIntro].
	bool segaIntro;

  /// Whether to say "Binghamton" in the SEGA style. See [EasterEggsSettings.segaSound].
  bool segaSound;

  /// Whether Clippy should appear by log messages. See [EasterEggsSettings.enableClippy].
  bool enableClippy;

  /// Whether to render Bad Apple in the Map page. See [EasterEggsSettings.badApple].
  bool badApple;

  /// Whether to render the DVD logo animation in the mini-dashboard screensaver. See [EasterEggsSettings.dvdLogoAnimation]
  bool dvdLogoAnimation;

	/// Fills in the fields with the given [initial] settings.
	EasterEggsSettingsBuilder(EasterEggsSettings initial) :
    badApple = initial.badApple,
    enableClippy = initial.enableClippy,
    segaSound = initial.segaSound,
		segaIntro = initial.segaIntro,
    dvdLogoAnimation = initial.dvdLogoAnimation;

	@override
	bool get isValid => true;

	@override
	EasterEggsSettings get value => EasterEggsSettings(
    segaIntro: segaIntro,
    segaSound: segaSound,
    enableClippy: enableClippy,
    badApple: badApple,
    dvdLogoAnimation: dvdLogoAnimation,
  );

	/// Updates the value of [EasterEggsSettings.segaIntro].
	void updateSegaIntro(bool input) {  // ignore: avoid_positional_boolean_parameters
		segaIntro = input;
		notifyListeners();
	}

  /// Updates the value of [segaSound].
  void updateSegaSound(bool input) {  // ignore: avoid_positional_boolean_parameters
    segaSound = input;
    notifyListeners();
  }

  /// Updates the value of [EasterEggsSettings.enableClippy].
  void updateClippy(bool input) {  // ignore: avoid_positional_boolean_parameters
    enableClippy = input;
    notifyListeners();
  }

  /// Updates the value of [badApple].
  void updateBadApple(bool input) {  // ignore: avoid_positional_boolean_parameters
    badApple = input;
    notifyListeners();
  }

  /// Updates the value of [dvdLogoAnimation].
  void updateDvdLogoAnimation(bool input) {  // ignore: avoid_positional_boolean_parameters
    dvdLogoAnimation = input;
    notifyListeners();
  }
}

/// A [ValueBuilder] representing an [ArmSettings].
class SettingsBuilder extends ValueBuilder<Settings> {
	/// The [NetworkSettings] view model.
	final NetworkSettingsBuilder network;

  /// The [BaseStationSettings] view moel.
  final BaseStationSettingsBuilder baseStation;

	/// The [ArmSettings] view model.
	final ArmSettingsBuilder arm;

	/// The [ScienceSettings] view model.
	final ScienceSettingsBuilder science;

  /// The [DashboardSettings] view model.
  final DashboardSettingsBuilder dashboard;

	/// The [EasterEggsSettings] view model.
	final EasterEggsSettingsBuilder easterEggs;

  /// The [SpeechSettings] view model.
  final SpeechSettingsBuilder speech;

	/// Whether the page is loading.
	bool isLoading = false;

  /// Modifies the user's settings.
  SettingsBuilder()
    : network = NetworkSettingsBuilder(models.settings.network),
      baseStation = BaseStationSettingsBuilder(models.settings.baseStation),
      arm = ArmSettingsBuilder(models.settings.arm),
      science = ScienceSettingsBuilder(models.settings.science),
      dashboard = DashboardSettingsBuilder(models.settings.dashboard),
      easterEggs = EasterEggsSettingsBuilder(models.settings.easterEggs),
      speech = SpeechSettingsBuilder(models.settings.speech) {
    network.addListener(notifyListeners);
    baseStation.addListener(notifyListeners);
    arm.addListener(notifyListeners);
    science.addListener(notifyListeners);
    dashboard.addListener(notifyListeners);
    easterEggs.addListener(notifyListeners);
    speech.addListener(notifyListeners);
  }

	@override
	bool get isValid => network.isValid
		&& arm.isValid
		&& science.isValid
    && dashboard.isValid
    && easterEggs.isValid
    && speech.isValid;

	@override
	Settings get value => Settings(
		network: network.value,
    baseStation: baseStation.value,
		arm: arm.value,
		science: science.value,
    dashboard: dashboard.value,
		easterEggs: easterEggs.value,
    speech: speech.value,
	);

	/// Saves the settings to the device.
	Future<void> save() async {
		isLoading = true;
		notifyListeners();
    if (value.dashboard.splitCameras != models.settings.dashboard.splitCameras) {
      // Need an if to avoid resetting throttle when trying to set throttle
      models.rover.setDefaultControls();
    }
    final resetSockets = !(const DeepCollectionEquality().equals(
      models.settings.network.toJson(),
      value.network.toJson(),
    ));
		await models.settings.update(value);
    if (resetSockets) {
      await models.sockets.reset();
    }
		models.video.reset();
		isLoading = false;
		notifyListeners();
	}
}
