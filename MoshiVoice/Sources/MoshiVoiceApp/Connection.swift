import SwiftUI
import Foundation
import AVFoundation

/// Connection class handles communication with backend using WebSocket.
class Connection: NSObject, ObservableObject {
    @Published var models: [ModelInfo] = []
    @Published var status: Status = .idle
    @Published var transcript: [TranscriptLine] = []
    @Published var errorMessage: String?
    
    // State management
    @Published var isListening: Bool = false
    @Published var isSpeaking: Bool = false
    
    // Audio playback queue (frames waiting to be sent to backend)
    @Published var audioQueue: [[Float32]] = []
    
    // Model management
    @Published var selectedModelId: String?
    
    // Status tracking
    @Published var progress: Double = 0.0
    @Published var statusMessage: String = ""
    
    // WebSocket connection
    private var websocket: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var pollingTimer: Timer?
    private var audioEngine: AudioEngine?
    
    // Audio callback queue for thread safety
    private let audioCallbackQueue = DispatchQueue(label: "com.moshi.audio.callback")
    
    // MARK: - Lifecycle
    
    override init() {
        super.init()
        // Initialize audio engine
        audioEngine = AudioEngine()
    }
    
    deinit {
        stopAll()
    }
    
    // MARK: - Connection (WebSocket)
    
    func connect() async throws {
        try stopAll()
        
        // Create WebSocket session
        let url = URL(string: "ws://127.0.0.1:8998/ws")!
        urlSession = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        websocket = urlSession!.webSocketTask(with: url)
        
        try await websocket!.connect()
        
        // Send "start" command to begin conversation
        try await sendCommand("start")
        
        print("[Swift] Connected (WebSocket mode)")
    }
    
    func disconnect() {
        stopAll()
        print("[Swift] Disconnected")
    }
    
    private func stopAll() {
        stopPolling()
        websocket?.cancel(with: .goingAway, reason: nil)
        websocket = nil
        urlSession = nil
        audioEngine?.stop()
    }
    
    // MARK: - WebSocket Communication
    
    func sendCommand(_ command: String) async throws {
        guard let websocket = websocket else {
            throw NSError(domain: "WebSocket", code: 1, userInfo: [NSLocalizedDescriptionKey: "No WebSocket connection"])
        }
        
        let message = ["data": command]
        let data = try JSONEncoder().encode(message)
        try await websocket.send(.data(data)).get()
    }
    
    func sendAudioSamples(_ samples: [Float32]) async throws {
        guard let websocket = websocket else {
            throw NSError(domain: "WebSocket", code: 1, userInfo: [NSLocalizedDescriptionKey: "No WebSocket connection"])
        }
        
        let message: [String: Any] = [
            "type": "audio",
            "data": samples.map { Float($0) }
        ]
        let data = try JSONEncoder().encode(message)
        try await websocket.send(.data(data)).get()
    }
    
    // MARK: - Polling (Fallback)
    
    private func startPolling() {
        pollingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { await self?.pollStatus() }
        }
        await pollStatus()
        await pollModels()
    }
    
    private func stopPolling() {
        pollingTimer?.invalidate()
        pollingTimer = nil
    }
    
    private func pollStatus() async {
        guard let url = URL(string: "http://127.0.1:8998/api/status") else { return }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(StatusResponse.self, from: data)
            
            DispatchQueue.main.async {
                self.status = response.status
                self.progress = response.progress
                self.statusMessage = response.message
            }
        } catch {
            print("[Swift] Poll status error: \(error)")
        }
    }
    
    private func pollModels() async {
        guard let url = URL(string: "http://127.0.0.1:8998/api/models") else { return }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let models = try JSONDecoder().decode([ModelInfo].self, from: data)
            
            DispatchQueue.main.async {
                self.models = models
                if let first = models.first {
                    self.selectedModelId = first.id
                    self.status = .ready
                }
            }
        } catch {
            print("[Swift] Poll models error: \(error)")
        }
    }
    
    // MARK: - Model Management
    
    func loadModel(_ modelId: String) async throws {
        let endpoint = modelId.contains("moshika")
            ? "/api/load/moshika"
            : modelId.contains("moshiko")
            ? "/api/load/moshiko"
            : nil
        
        guard let url = URL(string: "http://127.0.0.1:8998\(endpoint ?? "")") else { return }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(StatusResponse.self, from: data)
            
            DispatchQueue.main.async {
                self.status = response.status
                self.progress = response.progress
                self.statusMessage = response.message
            }
        } catch {
            print("[Swift] Failed to load model: \(error)")
        }
    }
    
    func refreshModels() async {
        await pollModels()
    }
    
    func refreshStatus() async {
        await pollStatus()
    }
    
    // MARK: - WebSocket Message Handling
    
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        DispatchQueue.main.async { [weak self] in
            self?.isListening = true
            self?.isSpeaking = false
        }
        print("[Swift] WebSocket opened")
    }
    
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        print("[Swift] WebSocket closed: \(closeCode)")
        Task { await self.pollStatus() }
    }
    
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didReceive message: URLSessionWebSocketTask.Message, completionHandler: @escaping () -> Void) {
        Task {
            await handleWebSocketMessage(webSocketTask, message: message)
            completionHandler()
        }
    }
    
    private func handleWebSocketMessage(_ webSocketTask: URLSessionWebSocketTask, message: URLSessionWebSocketTask.Message) async {
        switch message {
        case .data(let data):
            await handleAudioData(data)
        case .string(let string):
            await handleTextMessage(string)
        @unknown default:
            print("[Swift] Received unknown message type")
        }
    }
    
    private func handleAudioData(_ data: Data) async {
        audioCallbackQueue.async { [weak self] in
            guard let self = self else { return }
            
            do {
                let frame = try JSONDecoder().decode(AudioFrame.self, from: data)
                
                DispatchQueue.main.async {
                    self.isSpeaking = true
                    self.isListening = false
                    self.audioQueue.append(frame.audioSamples)
                }
                
                DispatchQueue.main.async {
                    self.transcript.append(TranscriptLine(
                        id: UUID().uuidString,
                        text: frame.audioText,
                        role: "model",
                        timestamp: Date()
                    ))
                }
                
            } catch {
                print("[Swift] Failed to decode audio frame: \(error)")
                DispatchQueue.main.async {
                    self?.errorMessage = "Failed to decode: \(error.localizedDescription)"
                }
            }
        }
    }
    
    private func handleTextMessage(_ text: String) async {
        audioCallbackQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Parse JSON text messages
            if let jsonData = text.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: jsonData, options: []) as? [String: Any],
               let type = json["type"] as? String {
                
                switch type {
                case "search_result":
                    if let query = json["query"] as? String,
                       let results = json["results"] as? String {
                        DispatchQueue.main.async {
                            self.isListening = false
                            self.transcript.append(TranscriptLine(
                                id: UUID().uuidString,
                                text: results,
                                role: "search",
                                timestamp: Date()
                            ))
                        }
                    }
                case "interrupted":
                    DispatchQueue.main.async {
                        self.isSpeaking = false
                        self.isListening = false
                    }
                default:
                    print("[Swift] Unknown text message type: \(type)")
                }
            } else {
                // Plain text transcript
                DispatchQueue.main.async {
                    self.isSpeaking = true
                    self.isListening = false
                    self.transcript.append(TranscriptLine(
                        id: UUID().uuidString,
                        text: text,
                        role: "model",
                        timestamp: Date()
                    ))
                }
            }
        }
    }
}

// MARK: - WebSocket Session Delegate

extension Connection: URLSessionWebSocketTaskDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.useCredential, URLCredential(user: "michael", password: "test", persistence: .forSession))
    }
}

// MARK: - Response Types

struct StatusResponse: Codable, Sendable {
    let status: Status
    let modelId: String?
    let progress: Double
    let message: String
    let isBargingIn: Bool?
    let inCooldown: Bool?
}

struct AudioFrame: Codable, Sendable {
    let audioText: String
    let audioSamples: [Float32]
    let audioCodebooks: [Int]
}

struct ModelResponse: Codable, Sendable {
    let hfId: String
    let name: String
    let size: Int64
}
