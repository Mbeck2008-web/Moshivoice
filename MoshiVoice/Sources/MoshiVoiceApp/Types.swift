import Foundation

/// Types shared across the app

public struct ModelInfo: Identifiable, Codable, Sendable {
    public var id: String
    public var name: String
    public var size: Int64
}

public struct TranscriptLine: Identifiable {
    public let id: String
    public let text: String
    public let role: String
    public let timestamp: Date
}

public enum Status: String, Codable, Sendable {
    case idle = "idle"
    case loading = "loading"
    case ready = "ready"
    case error = "error"
}
