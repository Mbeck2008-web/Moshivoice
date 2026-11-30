import SwiftUI

struct ContentView: View {
    @EnvironmentObject var connection: Connection
    @StateObject private var audioEngine = AudioEngine()
    @State private var showModelPicker = false
    @State private var isConversationRunning = false
    
    var body: some View {
        ZStack {
            OrbView(active: false)
            
            VStack(spacing: 20) {
                topBar()
                conversationArea()
                bottomControls()
            }
        }
        .padding(20)
        .frame(minHeight: 600)
    }
    
    // MARK: - Top bar
    private func topBar() -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("MoshiVoice")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Full-duplex voice · runs locally on your Mac")
                    .font(.caption2)
                    .foregroundStyle(.gray)
            }
            Spacer()
            if connection.models.isEmpty {
                ProgressView().tint(.purple).controlSize(.small)
            } else {
                Button(action: { showModelPicker = true }) {
                    Label(modelLabel, systemImage: "sparkles")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(white: 0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }
    
    private var modelLabel: String {
        if let id = connection.selectedModelId,
           let m = connection.models.first(where: { $0.id == id }) {
            return m.name
        }
        return "Select a model"
    }
    
    // MARK: - Conversation area
    private func conversationArea() -> some View {
        VStack(spacing: 20) {
            if !connection.models.isEmpty {
                liveConversationView(active: connection.isSpeaking || connection.isListening)
            } else {
                Text("Loading models...")
                    .font(.subheadline)
                    .foregroundStyle(.gray)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private func liveConversationView(active: Bool) -> some View {
        VStack(spacing: 16) {
            OrbView(active: active)
                .frame(height: 150)
            TranscriptView()
        }
    }
    
    // MARK: - Bottom controls
    private func bottomControls() -> some View {
        VStack(spacing: 12) {
            if !connection.models.isEmpty && !isConversationRunning {
                Button(action: {
                    Task {
                        self.startConversation()
                    }
                }) {
                    Text("Start Conversation")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            } else if isConversationRunning {
                Button(action: {
                    Task {
                        self.stopConversation()
                    }
                }) {
                    Text("Stop")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.red)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            } else {
                if let id = connection.selectedModelId, !connection.models.isEmpty {
                    Button(action: {
                        Task {
                            do {
                                try await connection.loadModel(id)
                            } catch {
                                print("[Swift] Failed to load model: \(error)")
                            }
                        }
                    }) {
                        Text("Download & Load")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Color.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                } else {
                    Text("Select a model above to begin.")
                        .font(.subheadline)
                        .foregroundStyle(.gray)
                }
            }
            
            if let error = connection.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
    
    // MARK: - Actions
    func startConversation() {
        Task {
            isConversationRunning = true
            try? await connection.connect()
            await processConversationLoop()
        }
    }
    
    func stopConversation() {
        isConversationRunning = false
        connection.disconnect()
        connection.isListening = false
        connection.isSpeaking = false
    }
    
    private func processConversationLoop() async {
        while isConversationRunning {
            try? await Task.sleep(for: .milliseconds(100))
            await processFrame()
        }
    }
    
    private func processFrame() async {
        if let samples = audioEngine.getLatestFrame() {
            try? await connection.sendAudioData(Array(samples))
        }
    }
}
