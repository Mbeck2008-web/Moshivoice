import AVFoundation
import AudioToolbox
import Foundation

/// Errors thrown while setting up the audio units.
enum AudioEngineError: Error, LocalizedError {
    case createFailed
    case channelSetupFailed
    case sampleRateSetupFailed
    case openFailed
    case startFailed
    case stopFailed

    var errorDescription: String? {
        switch self {
        case .createFailed: return "Failed to create audio unit"
        case .channelSetupFailed: return "Failed to set channel count"
        case .sampleRateSetupFailed: return "Failed to set sample rate"
        case .openFailed: return "Failed to open audio unit"
        case .startFailed: return "Failed to start audio unit"
        case .stopFailed: return "Failed to stop audio unit"
        }
    }
}

// MARK: - Microphone capture (input audio unit)

final class CaptureNode {
    static var instance: CaptureNode? = nil
    private var audioUnit: AudioUnit?
    /// Called on the audio thread with each captured frame.
    var onFrame: ((AVAudioBuffer) -> Void)?

    func start(sampleRate: Double, channels: Int) throws {
        Self.instance = self
        var au: AudioUnit = .invalid
        var callbackData: UnsafeMutablePointer<UnsafeMutablePointer<Void>>? = nil
        let status = AudioUnitCreate(
            &au,
            .input,
            .none,
            "MoshiVoiceCapture",
            0,
            captureRenderCallback,
            &callbackData,
            nil
        )
        guard status == .success else { throw AudioEngineError.createFailed }

        var numChannels = UInt32(channels)
        let chStatus = AudioUnitSetParameter(au, kAudioUnitParamNumChannels, &numChannels, false)
        guard chStatus == .success else { throw AudioEngineError.channelSetupFailed }

        var sampleRateValue = Float(sampleRate)
        let srStatus = AudioUnitSetParameter(au, kAudioUnitParamSampleRate, &sampleRateValue, false)
        guard srStatus == .success else { throw AudioEngineError.sampleRateSetupFailed }

        audioUnit = au
        try AudioUnitOpen(au)
        try AudioUnitStart(au)
    }

    func stop() throws {
        if let au = audioUnit {
            try? AudioUnitStop(au)
            try? AudioUnitClose(au)
        }
        audioUnit = nil
    }
}

/// C-compatible render callback for the capture (input) audio unit.
func captureRenderCallback(
    _status: inout OSStatus,
    _audioUnit: AudioUnit,
    _flags: UInt32,
    _inputBuffers: UnsafeMutablePointer<AudioBuffer>,
    _numInputBuffers: UInt32,
    _outputBuffers: UnsafeMutablePointer<AudioBuffer>,
    _numOutputBuffers: UInt32,
    _time: AVAudioTime,
    _clientData: UnsafeMutablePointer<Void>
) -> OSStatus {
    guard let node = CaptureNode.instance else { return .success }
    if Int(_numInputBuffers) > 0 {
        let inBuffer = _inputBuffers[0]
        guard let dataPtr = inBuffer.data, inBuffer.frameCount > 0 else { return .success }
        // Build an AVAudioBuffer from the raw mic samples and forward it.
        if let buffer = makeAVAudioBuffer(
            data: dataPtr,
            frameCount: Int(inBuffer.frameCount),
            channels: Int(inBuffer.channels),
            sampleRate: 24000
        ) {
            node.onFrame?(buffer)
        }
    }
    return .success
}

// MARK: - Speaker playback (custom output audio unit + ring buffer)

final class PlaybackNode {
    static var instance: PlaybackNode? = nil
    private var audioUnit: AudioUnit?
    private let lock = NSLock()
    private var samples: [Float] = []   // mono float32 samples waiting to play
    private var readIndex: Int = 0      // next sample index to consume

    /// Maximum buffered samples (~1.5s at 24 kHz mono) to bound latency.
    private let maxBufferedSamples = 36000

    /// Enqueue a buffer for playback (call from the main thread).
    func enqueue(_ buffer: AVAudioBuffer) {
        guard let data = buffer.data else { return }
        let n = Int(buffer.frameCount) * Int(buffer.channels)
        lock.lock()
        samples.append(contentsOf: Array(data[0..<n]))
        if samples.count - readIndex > maxBufferedSamples {
            let drop = samples.count - readIndex - maxBufferedSamples
            samples.removeFirst(drop)
            readIndex = max(0, readIndex - drop)
        }
        lock.unlock()
    }

    func start(sampleRate: Double, channels: Int) throws {
        Self.instance = self
        var au: AudioUnit = .invalid
        var callbackData: UnsafeMutablePointer<UnsafeMutablePointer<Void>>? = nil
        let status = AudioUnitCreate(
            &au,
            .none,
            .none,
            "MoshiVoicePlayback",
            0,
            playbackRenderCallback,
            &callbackData,
            nil
        )
        guard status == .success else { throw AudioEngineError.createFailed }

        var numChannels = UInt32(channels)
        let chStatus = AudioUnitSetParameter(au, kAudioUnitParamNumChannels, &numChannels, false)
        guard chStatus == .success else { throw AudioEngineError.channelSetupFailed }

        var sampleRateValue = Float(sampleRate)
        let srStatus = AudioUnitSetParameter(au, kAudioUnitParamSampleRate, &sampleRateValue, false)
        guard srStatus == .success else { throw AudioEngineError.sampleRateSetupFailed }

        audioUnit = au
        try AudioUnitOpen(au)

        // Connect the custom unit's output to the default speaker.
        var defaultOutput: AudioDeviceID = 0
        let devStatus = AudioDeviceGetDefaultOutput(&defaultOutput)
        guard devStatus == .success else { throw AudioEngineError.openFailed }
        let connectStatus = AudioUnitConnect(au, kAudioUnitIndexZero, defaultOutput, kAudioUnitIndexZero)
        guard connectStatus == .success else { throw AudioEngineError.openFailed }

        try AudioUnitStart(au)
    }

    func stop() throws {
        if let au = audioUnit {
            try? AudioUnitStop(au)
            try? AudioUnitClose(au)
        }
        audioUnit = nil
    }

    /// Clear any buffered audio (e.g., when stopping).
    func clear() {
        lock.lock()
        samples.removeAll()
        readIndex = 0
        lock.unlock()
    }

    /// Fill an output buffer from the ring buffer (called on the audio thread).
    func fillOutput(dataPtr: UnsafeMutablePointer<Float>, frameCount: Int, channels: Int) {
        let total = frameCount * channels
        lock.lock()
        for i in 0..<total {
            if readIndex < samples.count {
                dataPtr[i] = samples[readIndex]
                readIndex += 1
            } else {
                dataPtr[i] = 0
            }
        }
        // Compact the buffer occasionally to avoid unbounded growth.
        if readIndex > 100_000 && readIndex * 2 > samples.count {
            samples.removeFirst(readIndex)
            readIndex = 0
        }
        lock.unlock()
    }
}

/// C-compatible render callback for the playback (output) audio unit.
func playbackRenderCallback(
    _status: inout OSStatus,
    _audioUnit: AudioUnit,
    _flags: UInt32,
    _inputBuffers: UnsafeMutablePointer<AudioBuffer>,
    _numInputBuffers: UInt32,
    _outputBuffers: UnsafeMutablePointer<AudioBuffer>,
    _numOutputBuffers: UInt32,
    _time: AVAudioTime,
    _clientData: UnsafeMutablePointer<Void>
) -> OSStatus {
    guard let node = PlaybackNode.instance else { return .success }
    for i in 0..<Int(_numOutputBuffers) {
        let outBuffer = _outputBuffers[i]
        guard let dataPtr = outBuffer.data, outBuffer.frameCount > 0 else { continue }
        node.fillOutput(
            dataPtr: dataPtr,
            frameCount: Int(outBuffer.frameCount),
            channels: Int(outBuffer.channels)
        )
    }
    return .success
}

// MARK: - AudioEngine facade

/// Manages microphone capture and speaker playback for the voice conversation.
final class AudioEngine: ObservableObject {
    private var captureNode: CaptureNode?
    private var playbackNode: PlaybackNode?
    /// Called on the audio thread with each captured frame (AVAudioBuffer).
    var onCaptureFrame: ((AVAudioBuffer) -> Void)?

    /// Start capturing from the microphone at 24 kHz mono.
    func startCapture() throws {
        let node = CaptureNode()
        node.onFrame = { buffer in self.onCaptureFrame?(buffer) }
        try node.start(sampleRate: 24000, channels: 1)
        captureNode = node
    }

    /// Start playback (the PCM source unit).
    func startPlayback() throws {
        let node = PlaybackNode()
        try node.start(sampleRate: 24000, channels: 1)
        playbackNode = node
    }

    /// Enqueue a decoded buffer for playback.
    func enqueue(_ buffer: AVAudioBuffer) {
        playbackNode?.enqueue(buffer)
    }

    /// Stop the engine (capture + playback).
    func stop() throws {
        try? captureNode?.stop()
        try? playbackNode?.stop()
        captureNode = nil
        playbackNode = nil
    }
}

// MARK: - Helpers

/// Build an AVAudioBuffer from a raw float32 pointer.
func makeAVAudioBuffer(
    data: UnsafeMutablePointer<Float>,
    frameCount: Int,
    channels: Int,
    sampleRate: Double
) -> AVAudioBuffer? {
    guard let format = AVAudioFormat(sampleRate: sampleRate, channels: channels) else { return nil }
    guard let buffer = AVAudioBuffer(allocateFrames: frameCount, format: format) else { return nil }
    data.withMemoryRebound(to: Float.self, capacity: frameCount * channels) { ptr in
        buffer.data!.update(from: ptr.baseAddress!, count: frameCount * channels)
    }
    return buffer
}
