import Foundation
import AVFoundation

/// A single line in the conversation transcript.
struct TranscriptLine: Identifiable {
    let id = UUID().uuidString
    let role: Role
    let text: String
    enum Role: String { case user, model }
}

/// A selectable voice model from the backend registry.
struct ModelInfo: Identifiable, Codable {
    let id: String
    let label: String
    let hfRepo: String
    let quantized: Int
    let sizeGb: Double
    let description: String
    let active: Bool
}

/// Backend load status.
struct StatusInfo: Codable {
    let status: String   // idle | downloading | loading | ready | error
    var modelId: String?
    let progress: Double
    let message: String
}

/// Handles the WebSocket voice connection and the HTTP model/status API.
final class Connection: ObservableObject {
    @Published var models: [ModelInfo] = []
    @Published var status: StatusInfo? = nil
    @Published var selectedModelId: String? = nil
    @Published var isConnected: Bool = false
    @Published var isSpeaking: Bool = false   // model audio playing back
    @Published var isListening: Bool = false  // mic capture active
    @Published var transcript: [TranscriptLine] = []
    @Published var error: String? = nil

    private let baseUrl = "http://127.0.0.1:8998"
    private var ws: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Error>?
    private let sendQueue = DispatchQueue(label: "ws.send", qos: .userInitiated)

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertSnakeToCamelCase
        return d
    }

    // MARK: - HTTP API

    func refreshModels() {
        Task {
            do {
                let url = URL(string: "\(baseUrl)/api/models")!
                let (data, _) = try await URLSession.shared.data(from: url)
                let list = try decoder().decode([ModelInfo].self, from: data)
                DispatchQueue.main.async { self.models = list }
            } catch {
                DispatchQueue.main.async { self.error = "Cannot reach backend: \(error.localizedDescription)" }
            }
        }
    }

    func refreshStatus() {
        Task {
            do {
                let url = URL(string: "\(baseUrl)/api/status")!
                let (data, _) = try await URLSession.shared.data(from: url)
                let s = try decoder().decode(StatusInfo.self, from: data)
                DispatchQueue.main.async { self.status = s }
            } catch {}
        }
    }

    func loadModel(_ id: String) {
        selectedModelId = id
        Task {
            do {
                let url = URL(string: "\(baseUrl)/api/load/\(id)")!
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                _ = try await URLSession.shared.data(for: req)
            } catch {
                DispatchQueue.main.async { self.error = "Failed to start load: \(error.localizedDescription)" }
            }
        }
    }

    // MARK: - WebSocket voice connection

    func connect() {
        guard let url = URL(string: "\(baseUrl)/ws") else { return }
        isConnected = true
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            do {
                let (task, error) = try await URLSession.shared.webSocket(withURL: url)
                guard let task, error == nil else { return }
                self?.ws = task
                // Wait for handshake byte b"\x00"
                if let msg = try await task.receive() {
                    _ = msg
                }
                // Receive loop
                while true {
                    let msg = try await task.receive()
                    switch msg {
                    case .data(let data):
                        self?.handleData(data)
                    case .text(let text):
                        DispatchQueue.main.async {
                            self?.appendTranscript(role: .model, text: text)
                        }
                    case .close:
                        break
                    case .error:
                        break
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self?.isConnected = false
                    self?.isSpeaking = false
                    self?.isListening = false
                    self?.error = "WebSocket error: \(error.localizedDescription)"
                }
            }
        }
    }

    func disconnect() {
        isConnected = false
        isSpeaking = false
        isListening = false
        receiveTask?.cancel()
        sendQueue.async {
            ws?.cancel()
        }
        ws = nil
    }

    /// Send a captured PCM frame (float32 mono, 1920 samples) to the model.
    func sendFrame(_ buffer: AVAudioBuffer) {
        guard let data = buffer.data else { return }
        let n = Int(buffer.frameCount) * Int(buffer.channels)
        var payload = Data()
        payload.append(0x01)  // kind byte: audio
        payload.append(contentsOf: Array(data[0..<n]))
        sendQueue.async {
            ws?.send(.data(payload))
        }
    }

    /// Enqueue decoded model PCM for playback.
    func enqueuePlayback(_ samples: [Float]) {
        guard let buffer = makeBuffer(samples) else { return }
        // Dispatch to main so AudioEngine.enqueue is called consistently.
        DispatchQueue.main.async {
            self?.audioEngine?.enqueue(buffer)
        }
    }

    private var audioEngine: AudioEngine?

    /// Called by the app to wire up the audio engine.
    func attachAudioEngine(_ engine: AudioEngine) {
        audioEngine = engine
    }

    // MARK: - Helpers

    private func handleData(_ data: Data) {
        guard let first = data.first, first == 0x01 else { return }
        let body = data.subdata(data.index(data.startIndex, offsetBy: 1)..<data.endIndex)
        var samples = [Float]()
        samples.reserveCapacity(body.count / 4)
        // Decode float32 little-endian (native on Apple).
        for i in stride(from: 0, to: body.count - 3, by: 4) {
            let b = body[i..<i + 4]
            var f = Float(0)
            withUnsafeBytes(of: b) { raw in
                _ = raw.withMemoryRebound(to: Float.self, capacity: 1) { ptr in
                    f = ptr[0]
                }
            }
            samples.append(f)
        }
        if samples.isEmpty { return }
        DispatchQueue.main.async {
            self?.isSpeaking = true
            self?.enqueuePlayback(samples)
        }
    }

    private func makeBuffer(_ samples: [Float]) -> AVAudioBuffer? {
        guard let format = AVAudioFormat(sampleRate: 24000, channels: 1) else { return nil }
        guard let buffer = AVAudioBuffer(allocateFrames: Int(samples.count), format: format) else { return nil }
        samples.withUnsafeBufferPointer { ptr in
            buffer.data!.update(from: ptr.baseAddress!, count: samples.count)
        }
        return buffer
    }

    private func appendTranscript(role: TranscriptLine.Role, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Merge consecutive lines from the same role.
        if let last = transcript.last, last.role == role {
            transcript[transcript.count - 1] = TranscriptLine(role: role, text: last.text + " " + trimmed)
        } else {
            transcript.append(TranscriptLine(role: role, text: trimmed))
        }
    }

    func clearTranscript() {
        transcript.removeAll()
    }
}
