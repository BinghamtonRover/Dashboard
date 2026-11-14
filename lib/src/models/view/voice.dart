import "dart:async";
import "dart:io";

import "package:flutter/foundation.dart";
import "package:just_audio/just_audio.dart";
import "package:path_provider/path_provider.dart";
import "package:record/record.dart";
import "package:rover_dashboard/src/services/ai/speech.dart";

/// The state of the assistant's voice interface.
enum VoiceStatus {
  /// The microphone is closed.
  off,

  /// The microphone is opening and the speech server is being checked.
  starting,

  /// The detector is waiting for the wake word.
  listening,

  /// Speech is being captured.
  hearing,

  /// Parakeet is transcribing the last utterance.
  transcribing,

  /// The request was sent to the assistant.
  thinking,

  /// Qwen TTS is speaking the reply.
  speaking,

  /// Something went wrong.
  error,
}

/// Captures speech, listens for the wake word, and speaks assistant replies.
///
/// Only one [VoiceController] can own the microphone at a time, so opening the
/// AI assistant in more than one pane will not start competing recorders.
class VoiceController with ChangeNotifier {
  /// Creates a voice controller.
  ///
  /// [onCommand] receives everything said after the wake word, or the whole
  /// utterance while the assistant is waiting for a follow-up command.
  VoiceController({
    required SpeechService speech,
    required this.wakeWord,
    required this.onCommand,
    AudioRecorder? recorder,
    AudioPlayer? player,
  }) : _speech = speech,
       _recorder = recorder ?? AudioRecorder(),
       _player = player ?? AudioPlayer();

  static VoiceController? _active;

  final SpeechService _speech;
  final AudioRecorder _recorder;
  final AudioPlayer _player;

  /// The phrase that starts a spoken command.
  final String wakeWord;

  /// Called with a spoken request for the assistant.
  final Future<void> Function(String command) onCommand;

  final VoiceActivityDetector _detector = VoiceActivityDetector();
  final List<Uint8List> _pendingUtterances = [];
  StreamSubscription<Uint8List>? _audio;
  VoiceStatus _status = VoiceStatus.off;
  String? _error;
  String _lastTranscript = "";
  bool _isRunning = false;
  bool _isStarting = false;
  bool _awaitingCommand = false;
  bool _processing = false;
  bool _speaking = false;
  bool _disposed = false;

  /// Identifies the current playback request.
  ///
  /// Starting another reply, stopping the microphone, or disposing the
  /// controller invalidates older requests so a slow TTS response cannot
  /// start speaking after it has been superseded.
  int _playbackToken = 0;
  DateTime? _commandDeadline;
  DateTime? _ignoreUntil;

  /// Whether the microphone is open.
  bool get isRunning => _isRunning;

  /// The current state of the voice interface.
  VoiceStatus get status => _status;

  /// The last utterance Parakeet transcribed.
  String get lastTranscript => _lastTranscript;

  /// The last error, if any.
  String? get error => _error;

  /// Whether the assistant heard the wake word and is waiting for a request.
  bool get awaitingCommand => _awaitingCommand;

  /// A short description for the assistant page.
  String get statusText => switch (_status) {
    VoiceStatus.off => "Voice off",
    VoiceStatus.starting => "Starting voice...",
    VoiceStatus.listening =>
      _awaitingCommand
          ? "Listening for your command..."
          : 'Say "$wakeWord"',
    VoiceStatus.hearing => "Listening...",
    VoiceStatus.transcribing => "Transcribing with Parakeet...",
    VoiceStatus.thinking => "Thinking...",
    VoiceStatus.speaking => "Speaking with Qwen TTS...",
    VoiceStatus.error => _error ?? "Voice error",
  };

  /// Opens the microphone and starts listening for the wake word.
  Future<void> start() async {
    if (_isRunning || _disposed) return;
    if (_active != null && !identical(_active, this)) {
      _fail("Voice is already active in another AI pane.");
      return;
    }

    _isStarting = true;
    _setStatus(VoiceStatus.starting);
    try {
      if (!await _speech.isAvailable()) {
        if (_disposed || !_isStarting) return;
        _isStarting = false;
        _fail(
          "Speech server unavailable at ${_speech.baseUrl}. Start "
          "mlx_audio.server and try again.",
        );
        return;
      }
      if (_disposed || !_isStarting) return;
      if (!await _recorder.hasPermission()) {
        if (_disposed || !_isStarting) return;
        _isStarting = false;
        _fail("Microphone access was denied. Allow it in System Settings.");
        return;
      }
      if (!_isStarting) return;

      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: speechSampleRate,
          numChannels: 1,
          streamBufferSize: 320,
        ),
      );
      if (_disposed || !_isStarting) {
        await _recorder.stop();
        return;
      }
      _isStarting = false;
      _active = this;
      _isRunning = true;
      _error = null;
      _setStatus(VoiceStatus.listening);
      _audio = stream.listen(
        _onAudio,
        onError: (Object error) => _fail("Microphone error: $error"),
      );
    } on Object catch (error) {
      _isStarting = false;
      _releaseActive();
      _fail("Could not start voice: $error");
    }
  }

  /// Closes the microphone and stops any speech.
  Future<void> stop() async {
    _isStarting = false;
    _isRunning = false;
    _playbackToken++;
    _speaking = false;
    _awaitingCommand = false;
    _commandDeadline = null;
    await _audio?.cancel();
    _audio = null;
    try {
      await _recorder.stop();
    } on Object {
      // The recorder may already have stopped after a route change.
    }
    try {
      await _player.stop();
    } on Object {
      // The player may not have loaded anything yet.
    }
    _detector.reset();
    _pendingUtterances.clear();
    _releaseActive();
    _setStatus(VoiceStatus.off);
  }

  /// Speaks [text] with Qwen TTS.
  ///
  /// TTS does not require the microphone to be open. This lets the assistant
  /// read replies aloud when the operator has listening turned off or the
  /// microphone could not be started.
  Future<void> speak(String text) async {
    final spoken = text.trim();
    if (spoken.isEmpty || _disposed) return;

    final token = ++_playbackToken;
    _speaking = true;
    _awaitingCommand = false;
    _pendingUtterances.clear();
    _setStatus(VoiceStatus.speaking);
    File? file;
    String? failure;
    try {
      // Reset just_audio's playing flag; it stays true after playback ends.
      if (_player.playing) await _player.pause();
      if (token != _playbackToken || _disposed) return;
      final audio = await _speech.synthesize(spoken);
      if (token != _playbackToken || _disposed) return;
      final directory = await getTemporaryDirectory();
      file = File(
        "${directory.path}/burt_reply_"
        "${DateTime.now().microsecondsSinceEpoch}.wav",
      );
      await file.writeAsBytes(audio, flush: true);
      if (token != _playbackToken || _disposed) return;
      await _player.setFilePath(file.path);
      if (token != _playbackToken || _disposed) return;
      // Keep the reply at full volume; macOS otherwise inherits the player's
      // last gain, which may have been changed by another audio source.
      await _player.setVolume(1);
      if (token != _playbackToken || _disposed) return;
      await _player.play();
    } on Object catch (error) {
      failure = error is SpeechException
          ? error.message
          : "Could not speak the reply: $error";
    } finally {
      if (token == _playbackToken) {
        _speaking = false;
        _ignoreUntil = DateTime.now().add(const Duration(milliseconds: 500));
        _detector.reset();
        try {
          if (_player.playing) await _player.pause();
        } on Object {
          // The player may already have been disposed.
        }
      }
      if (file != null) {
        try {
          await file.delete();
        } on Object {
          // The temporary file is cleaned up by the OS if this fails.
        }
      }
      if (token == _playbackToken && !_disposed) {
        if (failure != null) {
          _fail(failure);
        } else {
          _setStatus(_isRunning ? VoiceStatus.listening : VoiceStatus.off);
        }
      }
    }
  }

  void _onAudio(Uint8List chunk) {
    if (!_isRunning || _speaking || _disposed) return;
    final ignoreUntil = _ignoreUntil;
    if (ignoreUntil != null && DateTime.now().isBefore(ignoreUntil)) return;

    final deadline = _commandDeadline;
    if (_awaitingCommand &&
        deadline != null &&
        DateTime.now().isAfter(deadline)) {
      _awaitingCommand = false;
      _commandDeadline = null;
      _setStatus(VoiceStatus.listening);
    }

    final wasSpeaking = _detector.isSpeaking;
    final utterances = _detector.add(chunk);
    if (!wasSpeaking && _detector.isSpeaking && _status == VoiceStatus.listening) {
      _setStatus(VoiceStatus.hearing);
    }
    for (final wav in utterances) {
      if (_processing) {
        // Keep one follow-up command while Parakeet finishes the last one.
        if (_pendingUtterances.length < 2) _pendingUtterances.add(wav);
      } else {
        unawaited(_handleUtterance(wav));
      }
    }
  }

  Future<void> _handleUtterance(Uint8List wav) async {
    if (!_isRunning || _processing || _disposed) return;
    _processing = true;
    _setStatus(VoiceStatus.transcribing);
    try {
      final transcript = await _speech.transcribe(wav);
      if (transcript.isEmpty || _disposed || !_isRunning) return;
      _lastTranscript = transcript;

      final match = WakeWord.detect(transcript, wakeWord);
      if (_awaitingCommand) {
        _awaitingCommand = false;
        _commandDeadline = null;
        await _submit(match.matched ? match.command : transcript);
      } else if (match.matched) {
        if (match.command.isEmpty) {
          _awaitingCommand = true;
          _commandDeadline = DateTime.now().add(const Duration(seconds: 12));
        } else {
          await _submit(match.command);
        }
      }
    } on Object catch (error) {
      _fail(
        error is SpeechException
            ? error.message
            : "Could not transcribe speech: $error",
      );
    } finally {
      _processing = false;
      if (_pendingUtterances.isNotEmpty && _isRunning && !_speaking) {
        unawaited(_handleUtterance(_pendingUtterances.removeAt(0)));
      } else if (_isRunning && !_speaking && _status != VoiceStatus.error) {
        _setStatus(VoiceStatus.listening);
      }
    }
  }

  Future<void> _submit(String command) async {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return;
    _awaitingCommand = false;
    _commandDeadline = null;
    _setStatus(VoiceStatus.thinking);
    try {
      await onCommand(trimmed);
    } on Object catch (error) {
      _fail("The assistant could not handle that request: $error");
    }
  }

  void _setStatus(VoiceStatus status) {
    _status = status;
    if (status != VoiceStatus.error) _error = null;
    _notify();
  }

  void _fail(String message) {
    _error = message;
    _status = VoiceStatus.error;
    _notify();
  }

  void _releaseActive() {
    if (identical(_active, this)) _active = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _isRunning = false;
    _playbackToken++;
    _releaseActive();
    unawaited(_audio?.cancel());
    _audio = null;
    unawaited(_recorder.dispose());
    unawaited(_player.dispose());
    _speech.dispose();
    super.dispose();
  }
}
