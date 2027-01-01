# WisperPaste and Whisper by Remskill

Reviewed 2027-01-01. WisperPaste describes this repository's implementation and recorded tests. Remskill describes its official website, not a hands-on trial or a measured performance benchmark.

| Area | WisperPaste 1.3.0 | Remskill's published offering |
| --- | --- | --- |
| Dictation | Fn hold, Gemini Live interim text insertion | Configurable shortcuts, hold/tap, live words |
| Offline | No; Google API connection required | Local Whisper/Parakeet transcription and Ollama AI advertised |
| AI actions | Output translation/transliteration | Ask, rewrite selections, screen-context answers, voice search and saved writing skills advertised |
| Dictionary | No persistent custom dictionary | Learning custom names/words advertised |
| History | Local SQLite, original/output text, search and copying | History advertised; storage internals not independently checked |
| Languages | Auto speech recognition; 19 output modes including native Hindi, mixed Hindi/English and Roman Hinglish | Broad multilingual recognition and English translation advertised; a dedicated Roman Hinglish preset not confirmed |
| Providers | User's Gemini API key, saved in Keychain | Account-based ChatGPT/Claude/Gemini options, local Ollama and API-provider options advertised |
| Privacy | Dictation audio goes to Google; conversion text also goes to Google; history remains local | Offline processing advertised; license and update checks may still use the network |
| Platforms | Apple Silicon macOS 13+ build | macOS and Windows advertised; phones described as upcoming |
| Cost | No app subscription implemented; Gemini free quotas or provider charges apply | Seven-day trial, followed by paid subscription on the current pricing page |
| Appearance | New light/dark soft surfaces and coral accent; native Mac controls | Soft raised/inset controls, coral accent and light/dark website appearance |

Sources: [homepage](https://whisper.remskill.com/), [current pricing](https://whisper.remskill.com/pricing), [offline details](https://whisper.remskill.com/features/offline).

Some older offline-page billing language differs from the current pricing page. No exact checkout price is asserted here. No signup, payment, microphone trial, offline network audit or same-audio speed/accuracy comparison of Remskill was performed. Website claims should not be treated as verified performance results.

The UI update does not add Remskill's extra AI capabilities to WisperPaste. Its own transcription, translation, history and login features retain their existing behavior and limits.
