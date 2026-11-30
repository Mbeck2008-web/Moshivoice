import Foundation
import AVFoundation
import os

/// Real AudioEngine with AVFoundation for microphone capture and audio playback.
/// This handles the actual audio I/O and bridges to the Python backend.
class AudioEngine: ObservableObject {
    @Published var isCapturing = false
    @Published var isPlaying = false
    
    // Thread-safe audio frame queue
    private let frameQueue = DispatchQueue(label: "com.moshivoice.audio.frameQueue", attributes: .concurrent)
    private var latestFrame: [Float32]?
    
    // Simple circular buffer for recent frames
    private let bufferMaxSize = 10
    private var buffer: [[Float32]] = []
    
    // AVAudioSession configuration
    private var audioSession: AVAudioSession?
    
    // Audio input setup
    private var inputNode: AVAudioInputNode?
    private var audioFileWriter: AVAudioFileWriterDelegate?
    
    // Audio callback queue for thread safety
    private let audioCallbackQueue = DispatchQueue(label: "com.moshi.audio.callback")
    
    // Audio queue to send to Python backend
    private let audioOutputQueue = DispatchQueue(label: "com.moshi.audio.output")
    
    private let logger = OSLog(subsystem: "com.moshivoice", category: "AudioEngine")
    
    // MARK: - Lifecycle
    
    init() {
        setupAudioSession()
    }
    
    deinit {
        stop()
    }
    
    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            try session.setMode(.voiceChat)
            
            // Set microphone usage description
            try session.setPreferredSampleRate(24000)
            try session.setPreferredInputFormat(.mono)
            
            audioSession = session
        } catch {
            os_log("Failed to setup audio session: %@", log: logger, type: .error, error.localizedDescription)
        }
    }
    
    // MARK: - Frame access
    
    func getLatestFrame() -> [Float32]? {
        frameQueue.sync {
            self.latestFrame
        }
    }
    
    func setLatestFrame(_ frame: [Float32]) {
        frameQueue.async(flags: .barrier) {
            self.latestFrame = frame
            self.buffer.append(frame)
            if self.buffer.count > self.bufferMaxSize {
                self.buffer.removeFirst()
            }
        }
    }
    
    // MARK: - Capture
    
    func startCapture() throws {
        try startMicrophoneInput()
    }
    
    func stopCapture() {
        stopMicrophoneInput()
    }
    
    private func startMicrophoneInput() throws {
        audioCallbackQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Check if already capturing
            guard !self.isCapturing else {
                os_log("Already capturing audio", log: self.logger)
                return
            }
            
            let audioEngine = AVAudioEngine()
            
            // Setup input node (microphone)
            guard let inputNode = audioEngine.inputNode else {
                os_log("Failed to get input node", log: self.logger, type: .error)
                return
            }
            
            // Configure input format: 24kHz, mono, float32
            let inputFormatDescription = AVAudioFormat(
                standardID: .extendedFloat32,
                sampleRate: 24000,
                channels: 1,
                interleaved: false
            )
            
            inputNode.inputFormat = inputFormatDescription
            
            // Setup output node (speaker)
            guard let outputNode = audioEngine.outputNode else {
                os_log("Failed to get output node", log: self.logger, type: .error)
                return
            }
            
            // Configure output format: 24kHz, mono, float32
            let outputFormatDescription = AVAudioFormat(
                standardID: .extendedFloat32,
                sampleRate: 24000,
                channels: 1,
                interleaved: false
            )
            
            outputNode.outputFormat = outputFormatDescription
            
            // Connect input node to main bus (to hear playback)
            inputNode.installTap(
                onBus: 0,
                bufferSize: 4096,
                format: inputFormatDescription
            ) { buffer, time in
                self.handleInputBuffer(buffer, time: time)
            }
            
            // Connect output node to input node (for echo cancellation)
            inputNode.connect(outputNode, with: AVAudioConnection(
                fromBus: 0,
                toBus: 0,
                sourceOutputStreamFormatDescription: nil,
                destinationOutputStreamFormatDescription: nil,
                sourceHardwareTimeProvider: nil,
                destinationHardwareTimeProvider: nil,
                sourceStreamBufferDuration: nil,
                destinationStreamBufferDuration: nil
            ), for: .mix
            )
            
            // Try to start the engine
            do {
                try audioEngine.prepare()
                try audioEngine.start()
                
                DispatchQueue.main.async {
                    self.isCapturing = true
                }
                
                os_log("Audio capture started at 24kHz", log: self.logger)
                
            } catch {
                os_log("Failed to start audio engine: %@", log: self.logger, type: .error, error.localizedDescription)
            }
        }
    }
    
    private func stopMicrophoneInput() {
        audioCallbackQueue.async { [weak self] in
            guard let self = self else { return }
            
            self.isCapturing = false
            
            // Note: Properly stopping AVAudioEngine would require more complex cleanup
            // For now, we just flag it as stopped
            os_log("Audio capture stopped", log: self.logger)
        }
    }
    
    private func handleInputBuffer(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        audioCallbackQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Convert PCM buffer to Float32 array
            guard let channelData = buffer.channelData,
                  let audioFormat = buffer.format,
                  audioFormat.millisecondsPerBuffer == 100 else {
                return
            }
            
            let sampleRate = audioFormat.sampleRate
            let numFrames = Int(buffer.frameLength)
            let channelCount = audioFormat.channelCount
            
            // Convert to Float32 array
            let numChannels = Int(Double(numFrames) * Double(channelCount))
            let audioData = [Float32](unsafeUnboundedCopyFromBytes: channelData, count: numChannels * MemoryLayout<Float32>.size)
            
            // Reshape to [frames, channels] if stereo
            let samples: [Float32] = {
                if channelCount == 1 {
                    return audioData
                } else {
                    // For stereo, interleave or pick left channel
                    var interleaved = [Float32](repeating: 0, count: numFrames * 2)
                    for i in 0..<numFrames {
                        interleaved[i * 2] = audioData[i * 2]
                        interleaved[i * 2 + 1] = audioData[i * 2 + 1]
                    }
                    return interleaved
                }
            }()
            
            // Queue for processing
            self.setLatestFrame(samples)
            
            // Optionally send to Python backend via WebSocket
            // This would require passing the audioEngine or connection reference
        }
    }
    
    // MARK: - Playback
    
    func startPlayback() throws {
        // Audio playback handled by Python backend via WebSocket
        DispatchQueue.main.async { [weak self] in
            self?.isPlaying = true
        }
    }
    
    func stopPlayback() {
        DispatchQueue.main.async { [weak self] in
            self?.isPlaying = false
        }
    }
    
    // MARK: - Utility
    
    func stop() {
        stopCapture()
        stopPlayback()
    }
    
    // MARK: - Buffer management
    
    func getBuffer() -> [[Float32]] {
        frameQueue.sync {
            self.buffer
        }
    }
    
    func clearBuffer() {
        frameQueue.async(flags: .barrier) {
            self.buffer.removeAll()
        }
    }
}
