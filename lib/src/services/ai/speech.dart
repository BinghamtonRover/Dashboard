import "dart:convert";
import "dart:math";
import "dart:typed_data";

import "package:http/http.dart" as http;
import "package:rover_dashboard/data.dart";

/// The sample rate used for microphone capture and Parakeet transcription.
const int speechSampleRate = 16000;

/// An error raised while talking to the local speech server.
class SpeechException implements Exception {
  /// A const constructor.
  const SpeechException(this.message);

  /// What went wrong.
  final String message;

  @override
  String toString() => message;
}

/// A match for the assistant's wake word in a transcript.
class WakeWordMatch {
  /// A const constructor.
  const WakeWordMatch({required this.matched, this.command = ""});

  /// A match that did not find the wake word.
  const WakeWordMatch.none() : matched = false, command = "";

  /// Whether the transcript contained the wake word.
  final bool matched;

  /// Everything said after the wake word, such as `show the map`.
  final String command;
}

/// Finds the assistant's wake word in a Parakeet transcript.
///
/// Parakeet may spell the assistant's name as Burt, Bert, Bird, or Bart, so
/// those variants are accepted. The command is whatever was said after the
/// wake word.
class WakeWord {
  /// Finds [wakeWord] in [transcript].
  static WakeWordMatch detect(String transcript, String wakeWord) {
    final spoken = transcript.trim();
    if (spoken.isEmpty) return const WakeWordMatch.none();

    final pattern = _patternFor(wakeWord);
    if (pattern == null) return const WakeWordMatch.none();
    final match = pattern.firstMatch(spoken.toLowerCase());
    if (match == null) return const WakeWordMatch.none();

    final command = spoken
        .substring(match.end)
        .replaceFirst(RegExp(r"^[\s,.;:!?\-–—]+"), "")
        .trim();
    return WakeWordMatch(matched: true, command: command);
  }

  /// Builds a pattern that tolerates punctuation and common spellings.
  static RegExp? _patternFor(String wakeWord) {
    final words = wakeWord
        .toLowerCase()
        .split(RegExp(r"\s+"))
        .map((word) => word.replaceAll(RegExp(r"[^a-z0-9']"), ""))
        .where((word) => word.isNotEmpty);
    final parts = <String>[];
    for (final word in words) {
      parts.add(switch (word) {
        "hey" || "hay" => r"(?:hey|hay|okay|ok)",
        "burt" || "bert" || "bird" => r"(?:burt|bert|bird|bart)",
        _ => RegExp.escape(word),
      });
    }
    if (parts.isEmpty) return null;

    return RegExp(
      r"(?:^|[^a-z0-9])" + parts.join(r"[\s,]+") + r"(?:$|[^a-z0-9])",
    );
  }
}

/// Encodes raw 16-bit PCM samples as a WAV file.
Uint8List pcm16ToWav(
  Uint8List pcm, {
  int sampleRate = speechSampleRate,
  int channels = 1,
}) {
  final header = ByteData(44);
  void ascii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      header.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  ascii(0, "RIFF");
  header.setUint32(4, 36 + pcm.lengthInBytes, Endian.little);
  ascii(8, "WAVE");
  ascii(12, "fmt ");
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * channels * 2, Endian.little);
  header.setUint16(32, channels * 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, "data");
  header.setUint32(40, pcm.lengthInBytes, Endian.little);

  final result = Uint8List(44 + pcm.lengthInBytes);
  result.setRange(0, 44, header.buffer.asUint8List());
  result.setRange(44, result.length, pcm);
  return result;
}

/// The normalized root-mean-square volume of 16-bit PCM samples.
double pcm16Rms(Uint8List pcm) {
  if (pcm.lengthInBytes < 2) return 0;
  final data = ByteData.sublistView(pcm);
  var sum = 0.0;
  var count = 0;
  for (var i = 0; i + 1 < pcm.lengthInBytes; i += 2) {
    final sample = data.getInt16(i, Endian.little) / 32768;
    sum += sample * sample;
    count++;
  }
  return count == 0 ? 0 : sqrt(sum / count);
}

/// Splits a continuous microphone stream into complete spoken utterances.
///
/// The detector keeps a short pre-roll so the first syllable is not clipped,
/// and ends an utterance after a period of silence or a maximum length. It
/// returns WAV files ready to send to Parakeet.
class VoiceActivityDetector {
  /// Creates a detector tuned for 16 kHz mono speech.
  VoiceActivityDetector({
    this.sampleRate = speechSampleRate,
    this.frameMs = 20,
    this.silenceMs = 700,
    this.preRollMs = 300,
    this.minSpeechMs = 250,
    this.maxUtteranceMs = 10000,
    this.threshold = 0.015,
  }) : _frameBytes = (sampleRate * frameMs ~/ 1000) * 2;

  /// The microphone sample rate.
  final int sampleRate;

  /// How much audio each volume check covers.
  final int frameMs;

  /// How much silence ends an utterance.
  final int silenceMs;

  /// How much audio before speech is kept.
  final int preRollMs;

  /// The shortest sound that counts as an utterance.
  final int minSpeechMs;

  /// The longest utterance that will be uploaded.
  final int maxUtteranceMs;

  /// The normalized volume that counts as speech.
  final double threshold;

  final int _frameBytes;
  final BytesBuilder _pending = BytesBuilder(copy: false);
  final List<Uint8List> _preRoll = [];
  final List<Uint8List> _frames = [];
  bool _speaking = false;
  int _silenceFrames = 0;
  int _speechFrames = 0;
  int _voicedFrames = 0;

  /// Whether speech is currently being captured.
  bool get isSpeaking => _speaking;

  /// Adds microphone bytes and returns any utterances that just finished.
  List<Uint8List> add(Uint8List chunk) {
    if (chunk.isEmpty) return const [];
    _pending.add(chunk);
    final bytes = _pending.takeBytes();
    final finished = <Uint8List>[];
    var offset = 0;
    while (bytes.lengthInBytes - offset >= _frameBytes) {
      final frame = Uint8List.sublistView(bytes, offset, offset + _frameBytes);
      final wav = _addFrame(frame);
      if (wav != null) finished.add(wav);
      offset += _frameBytes;
    }
    if (offset < bytes.lengthInBytes) {
      _pending.add(Uint8List.sublistView(bytes, offset));
    }
    return finished;
  }

  /// Forgets any partially captured speech.
  void reset() {
    _pending.clear();
    _preRoll.clear();
    _frames.clear();
    _speaking = false;
    _silenceFrames = 0;
    _speechFrames = 0;
    _voicedFrames = 0;
  }

  Uint8List? _addFrame(Uint8List frame) {
    final isSpeech = pcm16Rms(frame) >= threshold;

    if (!_speaking) {
      if (!isSpeech) {
        _preRoll.add(Uint8List.fromList(frame));
        final maximum = max(1, preRollMs ~/ frameMs);
        if (_preRoll.length > maximum) _preRoll.removeAt(0);
        return null;
      }
      _speaking = true;
      _frames.addAll(_preRoll);
      _frames.add(Uint8List.fromList(frame));
      _speechFrames = _frames.length;
      _voicedFrames = 1;
      _preRoll.clear();
      _silenceFrames = 0;
      return null;
    }

    _frames.add(Uint8List.fromList(frame));
    _speechFrames++;
    if (isSpeech) {
      _silenceFrames = 0;
      _voicedFrames++;
    } else {
      _silenceFrames++;
    }

    final quiet = _silenceFrames * frameMs >= silenceMs;
    final tooLong = _speechFrames * frameMs >= maxUtteranceMs;
    if (quiet || tooLong) return _finish();
    return null;
  }

  Uint8List? _finish() {
    final frames = List<Uint8List>.of(_frames);
    final voiced = _voicedFrames * frameMs;
    reset();
    if (voiced < minSpeechMs) return null;

    final pcm = BytesBuilder(copy: false);
    for (final frame in frames) {
      pcm.add(frame);
    }
    return pcm16ToWav(pcm.takeBytes(), sampleRate: sampleRate);
  }
}

/// Talks to a local mlx-audio server.
///
/// The server exposes OpenAI-compatible `/v1/audio/transcriptions` and
/// `/v1/audio/speech` endpoints. Parakeet handles transcription and Qwen3-TTS
/// speaks the assistant's replies, all on the operator's machine.
class SpeechService {
  /// Creates a service. A custom [client] and [baseUrl] make it testable.
  SpeechService({
    http.Client? client,
    Uri? baseUrl,
    String? transcriptionModel,
    String? speechModel,
    String? voice,
  }) : _client = client ?? http.Client(),
       baseUrl = baseUrl ?? Uri.parse(SpeechSettings.defaultServerUrl),
       transcriptionModel =
           transcriptionModel ?? SpeechSettings.defaultTranscriptionModel,
       speechModel = speechModel ?? SpeechSettings.defaultSpeechModel,
       voice = voice ?? SpeechSettings.defaultVoice;

  final http.Client _client;

  /// Where the local speech server is listening.
  final Uri baseUrl;

  /// The Parakeet model used for transcription.
  final String transcriptionModel;

  /// The Qwen3-TTS model used for speech.
  final String speechModel;

  /// The Qwen3-TTS voice used for speech.
  final String voice;

  /// Whether the speech server is running.
  Future<bool> isAvailable() async {
    try {
      final response = await _client
          .get(baseUrl.resolve("/v1/models"))
          .timeout(const Duration(seconds: 3));
      return response.statusCode == 200;
    } on Exception {
      return false;
    }
  }

  /// Transcribes a WAV recording with Parakeet.
  Future<String> transcribe(Uint8List wav) async {
    final request =
        http.MultipartRequest(
            "POST",
            baseUrl.resolve("/v1/audio/transcriptions"),
          )
          ..fields["model"] = transcriptionModel
          ..fields["response_format"] = "json"
          ..files.add(
            http.MultipartFile.fromBytes(
              "file",
              wav,
              filename: "speech.wav",
            ),
          );

    http.Response response;
    try {
      final streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 60));
      response = await http.Response.fromStream(streamed);
    } on Exception catch (error) {
      throw SpeechException("Could not reach the speech server: $error");
    }

    if (response.statusCode != 200) {
      throw SpeechException(
        "Parakeet returned ${response.statusCode}: ${response.body}",
      );
    }

    final body = utf8.decode(response.bodyBytes).trim();
    if (body.isEmpty) return "";
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded["text"] is String) {
        return (decoded["text"] as String).trim();
      }
    } on FormatException {
      // Some compatible servers return the transcript as plain text.
    }
    return body;
  }

  /// Speaks [text] with Qwen3-TTS and returns a WAV file.
  Future<Uint8List> synthesize(String text) async {
    http.Response response;
    try {
      response = await _client
          .post(
            baseUrl.resolve("/v1/audio/speech"),
            headers: const {"content-type": "application/json"},
            body: jsonEncode({
              "model": speechModel,
              "input": text,
              "voice": voice,
              "response_format": "wav",
            }),
          )
          .timeout(const Duration(minutes: 2));
    } on Exception catch (error) {
      throw SpeechException("Could not reach the speech server: $error");
    }

    if (response.statusCode != 200) {
      throw SpeechException(
        "Qwen TTS returned ${response.statusCode}: ${response.body}",
      );
    }

    final contentType = response.headers["content-type"] ?? "";
    if (contentType.contains("application/json")) {
      throw SpeechException("Qwen TTS returned an error: ${response.body}");
    }
    if (response.bodyBytes.isEmpty) {
      throw const SpeechException("Qwen TTS returned no audio");
    }
    return Uint8List.fromList(response.bodyBytes);
  }

  /// Releases the HTTP client.
  void dispose() => _client.close();
}
