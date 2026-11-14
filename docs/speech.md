# Voice assistant

The AI Assistant page can listen for the wake word **“hey burt”** and read its
replies aloud. Speech recognition uses NVIDIA **Parakeet** and speech synthesis
uses **Qwen3-TTS**, both served locally by
[mlx-audio](https://github.com/Blaizzy/mlx-audio) on Apple Silicon. Audio never
leaves the operator's machine; the dashboard talks to the server over loopback.

## Start the speech server

```bash
pip install -U "mlx-audio[server]"
mlx_audio.server --host 127.0.0.1 --port 8000
```

The first transcription or speech request downloads the models. The defaults
the dashboard uses are:

| Purpose | Model |
| --- | --- |
| Transcription | `mlx-community/parakeet-tdt-0.6b-v3` |
| Speech | `mlx-community/Qwen3-TTS-12Hz-0.6B-CustomVoice-8bit` |
| Voice | `Vivian` |

Check that the server is ready:

```bash
curl http://127.0.0.1:8000/v1/models
```

The server also exposes the standard OpenAI-compatible routes:

- `POST /v1/audio/transcriptions` with a WAV file and a `model` field
- `POST /v1/audio/speech` with `{model, input, voice, response_format: "wav"}`

## Use it

1. Open the **AI Assistant** page.
2. The microphone starts automatically when **Settings → Voice → Listen for the
   wake word** is enabled. Use the microphone button beside the chat box to
   stop or restart it.
3. Say **“hey burt, show the map”** in one breath, or say **“hey burt”** and
   then the request after the assistant acknowledges it.
4. Replies are spoken automatically when **Speak replies with Qwen TTS** is on.

The page only listens while the AI Assistant is open. Only one pane can own the
microphone at a time; opening the assistant in another pane will report that
voice is already active.

## How it works

1. The microphone is captured as 16 kHz mono PCM.
2. A voice activity detector keeps 300 ms of pre-roll and ends an utterance
   after 700 ms of silence (or 10 seconds of speech).
3. The utterance is wrapped in a WAV header and posted to
   `/v1/audio/transcriptions` for Parakeet.
4. The wake word is matched in the transcript. Everything after it is sent to
   the existing Ollama assistant; if only the wake word was said, the next
   utterance is used as the request.
5. The assistant's reply is cleaned of dashboard formatting and posted to
   `/v1/audio/speech` for Qwen3-TTS, then played with `just_audio`.

## Configuration

The **Voice** tab in Settings stores:

- whether to listen automatically,
- whether to speak replies,
- the wake word (default `hey burt`),
- the speech server URL (default `http://127.0.0.1:8000`),
- the Parakeet model,
- the Qwen3-TTS model,
- the Qwen3-TTS voice.

If the server runs on another machine, change the URL to that machine's address
and make sure port 8000 is reachable.

## Troubleshooting

- **“Speech server unavailable”**: start `mlx_audio.server` and confirm
  `curl http://127.0.0.1:8000/v1/models` returns JSON.
- **No microphone prompt**: allow the dashboard in **System Settings → Privacy &
  Security → Microphone**. The macOS bundle includes the required usage
  description and audio-input entitlement.
- **First request is slow**: mlx-audio downloads Parakeet and Qwen3-TTS on the
  first call. Try a short test with `curl` before using the wake word.
- **Wake word missed**: speak the phrase and the request without a long pause,
  or say “hey burt” first and wait for the page to show “Listening for your
  command...”. Parakeet may spell the name Bert or Bird; those are accepted.
- **The assistant talks over itself**: the microphone is ignored while Qwen TTS
  plays and for 500 ms afterwards.
