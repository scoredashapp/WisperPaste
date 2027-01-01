import AppKit
import AVFoundation

/// One connection per hold. PCM is streamed in memory; no recording files.
@MainActor final class LiveSession {
    var socket: URLSessionWebSocketTask?
    var engine: AVAudioEngine?
    var receiveTask: Task<Void, Never>?
    var sendTask: Task<Void, Never>?
    var pending: [Data] = []
    var ready = false
    var ending = false
    var closed = false
    var committed = ""
    var onText: ((String) -> Void)?
    var onReady: (() -> Void)?
    var onDone: ((String?) -> Void)?
    var timeout: Task<Void, Never>?
    var session: URLSession?

    func start(key: String, model: String, captureMicrophone: Bool = true) throws {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        var request = URLRequest(url: URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let ws = session!.webSocketTask(with: request); socket = ws; ws.resume()
        receiveTask = Task { [weak self] in
            guard let self else { return }
            do {
                while !self.closed {
                    let message = try await ws.receive()
                    let data: Data
                    switch message { case .data(let d): data = d; case .string(let s): data = Data(s.utf8); @unknown default: continue }
                    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    if let error = obj["error"] as? [String: Any] { throw VoiceError.message(error["message"] as? String ?? "Gemini Live error") }
                    if obj["setupComplete"] != nil {
                        self.ready = true; self.timeout?.cancel(); self.onReady?()
                        for chunk in self.pending { self.sendAudio(chunk) }; self.pending.removeAll()
                        if self.ending { self.sendEnd() }
                    }
                    if let content = obj["serverContent"] as? [String: Any] {
                        if let interim = content["interimInputTranscription"] as? [String: Any], let text = interim["text"] as? String {
                            self.onText?(self.committed + text)
                        }
                        if let final = content["inputTranscription"] as? [String: Any], let text = final["text"] as? String {
                            self.committed += text; self.onText?(self.committed)
                        }
                        if self.ending && (content["turnComplete"] as? Bool == true || content["generationComplete"] as? Bool == true) { self.complete(nil); return }
                    }
                }
            } catch {
                if !self.closed {
                    let reason = String(data: ws.closeReason ?? Data(), encoding: .utf8)
                    self.complete(reason?.isEmpty == false ? reason : error.localizedDescription)
                }
            }
        }
        send(["setup": ["model": "models/" + model, "generationConfig": ["responseModalities": ["TEXT"]], "inputAudioTranscription": ["mode": "VERBATIM", "languageCodes": []]]])
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled else { return }; self?.complete("Gemini Live connection timed out.")
        }
        guard captureMicrophone else { return }
        let audio = AVAudioEngine(); engine = audio
        let node = audio.inputNode
        let input = node.outputFormat(forBus: 0)
        guard input.sampleRate > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else { throw VoiceError.message("Microphone format is unavailable.") }
        node.installTap(onBus: 0, bufferSize: 2048, format: input) { [weak self] buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / input.sampleRate) + 32
            guard let pcm = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
            var supplied = false
            var conversionError: NSError?
            converter.convert(to: pcm, error: &conversionError) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true; status.pointee = .haveData; return buffer
            }
            guard conversionError == nil, let bytes = pcm.int16ChannelData, pcm.frameLength > 0 else { return }
            let data = Data(bytes: bytes[0], count: Int(pcm.frameLength) * 2)
            Task { @MainActor [weak self] in self?.push(data) }
        }
        audio.prepare(); try audio.start()
    }
    func push(_ data: Data) {
        guard !closed, !ending else { return }
        if ready { sendAudio(data) }
        else {
            pending.append(data)
            if pending.reduce(0, { $0 + $1.count }) > 480_000 { complete("Connection too slow. Please try again.") }
        }
    }
    func sendAudio(_ data: Data) { send(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": data.base64EncodedString()]]]) }
    func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let ws = socket else { return }
        let previous = sendTask
        sendTask = Task { [weak self] in
            await previous?.value
            guard let self, !self.closed else { return }
            do { try await ws.send(.data(data)) }
            catch { self.complete("Could not send audio to Gemini Live.") }
        }
    }
    func stopMic() {
        if let engine { engine.inputNode.removeTap(onBus: 0); engine.stop() }; engine = nil
    }
    func finish() {
        guard !closed, !ending else { return }; ending = true; stopMic()
        if ready { sendEnd() }
    }
    func sendEnd() {
        send(["realtimeInput": ["audioStreamEnd": true]])
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.complete("Final response timed out; live text has been kept.")
        }
    }
    func complete(_ error: String?) {
        guard !closed else { return }; closed = true; stopMic(); timeout?.cancel()
        socket?.cancel(with: .normalClosure, reason: nil); socket = nil
        session?.invalidateAndCancel(); session = nil; pending.removeAll()
        onDone?(error); onDone = nil
    }
    func cancel() { onDone = nil; complete(nil); receiveTask?.cancel(); sendTask?.cancel() }
}
