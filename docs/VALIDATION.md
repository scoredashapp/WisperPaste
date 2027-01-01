# Validation — 2027-01-01

- A user-authorized temporary Gemini key successfully listed models (HTTP 200).
- Gemini Transcribe Live 1 and native-audio Live sessions accepted a WebSocket setup. Production live dictation uses Transcribe Live 1, not the conversational audio model.
- A synthetic spoken English fixture was streamed in 100 ms PCM chunks at its real playback pace. First interim transcript arrived at 0.69 seconds after audio streaming began; later words arrived continuously before end-of-audio. This is an observation from one connection, not a latency guarantee.
- Native Swift integration used the production LiveSession and LiveWriter, with a disposable NSTextView. It received 21 transcript updates, 20 before releasing the stream. Actual inserted text matched the writer's tracked text. Switching foreground app paused insertion and preserved the transcript as designed.
- Test exposed that the API ends this stream with generationComplete rather than turnComplete. Both are now recognized, avoiding a needless final timeout.
- Test API errors were empty. Proper names were imperfect in the English synthetic sample (Hemnth was not recognized exactly); transcription accuracy is not guaranteed.
- Keychain save/read round trip succeeded. Credentials are excluded from source, assets and test reports.
- Hindi synthetic speech also streamed successfully: first interim at 0.95 seconds, final transcript at 5.45 seconds; final Hindi text matched the spoken sentence.
- Physical Fn + actual microphone + insertion into every external app is not fully covered by the synthetic test. User microphone, input permissions and a real hold-to-talk check remain necessary after a changed local signature.

The test harness is provided under Tests for reproducibility. The API key and audio fixture are not committed.
