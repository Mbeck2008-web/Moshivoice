import SwiftUI

struct ContentView: View {
    @StateObject private var connection = Connection()
    @StateObject private var audioEngine = AudioEngine()
    @StateObject private var backend = BackendManager()
    @State private var isConversationRunning = false
    @State private var showModelPicker = false
    @State private var isStartingBackend = false

    // Conversation state derived from the backend status.
    private var loadStatus: String { connection.status?.status ?? "idle" }
    private var modelReady: Bool { loadStatus == "ready" }

    var body: some View {
        ZStack {
            Color(white: 0.05).ignoresSafeArea()
            VStack(spacing: 16) {
                topBar()
                conversationArea()
                bottomControls()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .onAppear(perform: startApp)
        .onDisappear(perform: stopConversation)
        .sheet(isPresented: $showModelPicker) {
            ModelPickerView(models: connection.models, selection: $connection.selectedModelId)
                .frame(width: 420, height: 360)
        }
    }

    // MARK: - App startup

    private func startApp() {
        isStartingBackend = true
        if backend.checkIfRunning() {
            isStartingBackend = false
            connection.refreshModels()
        } else {
            backend.launchBackend()
            // Poll until backend is ready (up to 30s)
            Task {
                for _ in 0..<30 {
                    try? await Task.sleep(for: .seconds(1))
                    if self.backend.checkIfRunning() {
                        self.isStartingBackend = false
                        self.connection.refreshModels()
                        return
                    } else if !self.backend.isRunning {
                        self.isStartingBackend = false
                        self.connection.error = "Failed to start backend. See console for details."
                        return
                    }
                }
                self.isStartingBackend = false
                self.connection.error = "Backend did not start in time."
            }
        }
    }

    // MARK: - Top bar

    private func topBar() -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("MoshiVoice")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Full-duplex voice · runs locally on your Mac")
                    .font(.caption)
                    .foregroundStyle(Color(white: 0.5))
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
            return m.label
        }
        return "Select a model"
    }

    // MARK: - Conversation area

    private func conversationArea() -> some View {
        VStack(spacing: 20) {
            if isStartingBackend {
                startupIndicator()
            } else if !modelReady {
                onboardingView()
            } else {
                liveConversationView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func startupIndicator() -> some View {
        VStack(spacing: 16) {
            OrbView(active: true)
                .frame(height: 140)
            Text("Starting local inference engine…")
                .font(.subheadline)
                .foregroundStyle(Color(white: 0.7))
            ProgressView()
                .tint(.purple)
                .controlSize(.large)
        }
    }

    private func onboardingView() -> some View {
        VStack(spacing: 24) {
            OrbView(active: false)
                .frame(height: 160)
            if loadStatus == "downloading" || loadStatus == "loading" {
                VStack(spacing: 12) {
                    Text(connection.status?.message ?? "")
                        .font(.subheadline)
                        .foregroundStyle(Color(white: 0.7))
                        .frame(maxWidth: .infinity, alignment: .center)
                    ProgressView(value: connection.status?.progress ?? 0)
                        .tint(.purple)
                        .frame(height: 8)
                }
            } else if loadStatus == "error" {
                Text(connection.status?.message ?? "Load failed")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                Text("Pick a voice model and download it to get started.")
                    .font(.subheadline)
                    .foregroundStyle(Color(white: 0.6))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private func liveConversationView() -> some View {
        VStack(spacing: 16) {
            OrbView(active: connection.isSpeaking || connection.isListening)
                .frame(height: 150)
            TranscriptView(lines: connection.transcript)
        }
    }

    // MARK: - Bottom controls

    private func bottomControls() -> some View {
        VStack(spacing: 12) {
            if modelReady && !isConversationRunning {
                Button(action: startConversation) {
                    Text("Start Conversation")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            } else if isConversationRunning {
                Button(action: stopConversation) {
                    Text("Stop")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.red)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            } else {
                // Model not ready yet — show load button if a model is selected.
                if let id = connection.selectedModelId, !modelReady {
                    Button(action: { connection.loadModel(id) }) {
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
                        .foregroundStyle(Color(white: 0.5))
                }
            }

            if let error = connection.error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    // MARK: - Actions

    private func startConversation() {
        do {
            try audioEngine.startCapture()
            let conn = connection
            audioEngine.onCaptureFrame = { buffer in
                conn.sendFrame(buffer)
            }
            try? audioEngine.startPlayback()
            connection.attachAudioEngine(audioEngine)
            connection.connect()
            connection.isListening = true
            isConversationRunning = true
        } catch {
            connection.error = "Audio error: \(error.localizedDescription)"
        }
    }

    private func stopConversation() {
        isConversationRunning = false
        connection.disconnect()
        try? audioEngine.stop()
        connection.isListening = false
        connection.isSpeaking = false
    }
}
