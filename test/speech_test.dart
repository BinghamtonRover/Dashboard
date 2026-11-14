// Verification for wake-word parsing, WAV encoding, voice activity, and the
// OpenAI-compatible Parakeet/Qwen speech client.

import "dart:convert";
import "dart:math";
import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:rover_dashboard/data.dart";
import "package:rover_dashboard/src/services/ai/speech.dart";

/// Builds mono 16-bit PCM for [milliseconds] of a [frequency] tone.
Uint8List tone(
  int milliseconds, {
  double amplitude = 0.2,
  double frequency = 440,
}) {
  final samples = speechSampleRate * milliseconds ~/ 1000;
  final data = ByteData(samples * 2);
  for (var i = 0; i < samples; i++) {
    final value = sin(2 * pi * frequency * i / speechSampleRate) * amplitude;
    data.setInt16(i * 2, (value * 32767).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

/// Builds mono 16-bit PCM silence.
Uint8List silence(int milliseconds) =>
    Uint8List(speechSampleRate * milliseconds ~/ 1000 * 2);

/// Reads an unsigned 32-bit little-endian value.
int uint32(Uint8List bytes, int offset) =>
    ByteData.sublistView(bytes).getUint32(offset, Endian.little);

void main() {
  group("wake word", () {
    test("finds the wake word and the command after it", () {
      final match = WakeWord.detect("Hey, Burt, show the map.", "hey burt");
      expect(match.matched, isTrue);
      expect(match.command, "show the map.");
    });

    test("accepts the spellings Parakeet may produce", () {
      for (final name in ["bert", "bird", "bart"]) {
        final match = WakeWord.detect("hey $name open the arm", "hey burt");
        expect(match.matched, isTrue, reason: name);
        expect(match.command, "open the arm", reason: name);
      }
    });

    test("allows a bare wake word", () {
      final match = WakeWord.detect("Hey Burt.", "hey burt");
      expect(match.matched, isTrue);
      expect(match.command, isEmpty);
    });

    test("does not match a longer name", () {
      expect(
        WakeWord.detect("hey burton show the map", "hey burt").matched,
        isFalse,
      );
      expect(WakeWord.detect("show the map", "hey burt").matched, isFalse);
    });
  });

  group("WAV encoding", () {
    test("writes a mono 16-bit WAV header", () {
      final wav = pcm16ToWav(Uint8List(320));
      expect(ascii.decode(wav.sublist(0, 4)), "RIFF");
      expect(ascii.decode(wav.sublist(8, 12)), "WAVE");
      expect(uint32(wav, 4), 36 + 320);
      expect(uint32(wav, 24), speechSampleRate);
      expect(uint32(wav, 40), 320);
      expect(wav.length, 44 + 320);
    });
  });

  group("voice activity", () {
    test("returns one complete utterance and not raw silence", () {
      final detector = VoiceActivityDetector();
      expect(detector.add(silence(300)), isEmpty);
      expect(detector.add(tone(600)), isEmpty);
      final utterances = detector.add(silence(800));
      expect(utterances, hasLength(1));
      expect(utterances.single.length, greaterThan(44));
      expect(detector.add(silence(800)), isEmpty);
    });

    test("rejects a blip too short to be speech", () {
      final detector = VoiceActivityDetector();
      expect(detector.add(tone(100)), isEmpty);
      expect(detector.add(silence(800)), isEmpty);
    });
  });

  group("speech service", () {
    test("sends Parakeet a multipart WAV and reads the transcript", () async {
      late http.Request captured;
      final service = SpeechService(
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({"text": "hey burt show the map"}),
            200,
            headers: {"content-type": "application/json"},
          );
        }),
      );

      final transcript = await service.transcribe(Uint8List(320));

      expect(captured.method, "POST");
      expect(captured.url.path, "/v1/audio/transcriptions");
      expect(captured.headers["content-type"], contains("multipart/form-data"));
      final body = latin1.decode(captured.bodyBytes);
      expect(body, contains("parakeet-tdt-0.6b-v3"));
      expect(body, contains("speech.wav"));
      expect(transcript, "hey burt show the map");
    });

    test("asks Qwen TTS for a WAV and returns the audio bytes", () async {
      late http.Request captured;
      final service = SpeechService(
        client: MockClient((request) async {
          captured = request;
          return http.Response.bytes(
            [1, 2, 3, 4],
            200,
            headers: {"content-type": "audio/wav"},
          );
        }),
      );

      final audio = await service.synthesize("Hello, operator.");

      expect(captured.url.path, "/v1/audio/speech");
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body["model"], contains("Qwen3-TTS"));
      expect(body["input"], "Hello, operator.");
      expect(body["voice"], "Vivian");
      expect(body["response_format"], "wav");
      expect(audio, [1, 2, 3, 4]);
    });
  });

  test("speech settings survive a JSON round trip", () {
    final settings = Settings.fromJson({});
    expect(settings.speech.enabled, isTrue);
    expect(settings.speech.wakeWord, "hey burt");
    expect(settings.speech.serverUrl, SpeechSettings.defaultServerUrl);

    final restored = Settings.fromJson(settings.toJson());
    expect(restored.speech.speechModel, settings.speech.speechModel);
    expect(restored.speech.transcriptionModel, settings.speech.transcriptionModel);
    expect(restored.speech.voice, settings.speech.voice);
  });
}
