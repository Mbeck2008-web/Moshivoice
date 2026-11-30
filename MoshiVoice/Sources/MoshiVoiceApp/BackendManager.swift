import Foundation

/// Manages launching and monitoring the Python inference backend.
final class BackendManager: ObservableObject {
    @Published var isRunning = false
    @Published var error: String? = nil

    private let port = 8998
    private var process: Process?

    /// Check if the backend is reachable on localhost:port.
    func checkIfRunning() -> Bool {
        let url = URL(string: "http://127.0.0.1:\(port)/api/status")!
        return URLSession.shared.dataTask(with: url) { data, _, _ in
            // We'll use a synchronous approach via the connection class instead
        }
        // Simpler: just try to connect with a short timeout
        var result = false
        let semaphore = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(port)/api/status")!) { data, _, _ in
            if data != nil { result = true }
            semaphore.signal()
        }.resume()
        semaphore.wait(for: 2)
        return result
    }

    /// Launch the Python backend from the project directory or bundled resources.
    func launchBackend() {
        // Determine the path to the backend module
        let appDir = Bundle.main.bundlePath
        // In .app bundle: Contents/Resources/backend/
        // In dev (swift build): go up 3 levels to project root
        var backendDir: String
        if appDir.contains(".app") {
            backendDir = "\(appDir)/Resources/backend"
        } else {
            // Dev mode: find project root relative to binary
            let binaryPath = Bundle.main.bundleURL.path
            let parts = binaryPath.components(separatedBy: "/")
            // build/Release/MoshiVoiceApp -> go up 3 to MoshiVoice/, then to project root
            backendDir = parts.dropLast(3).joined(separator: "/") + "/backend"
        }

        // Find Python interpreter
        let pythonPath = findPython()
        guard let pythonPath else {
            error = "Could not find Python 3.10+ on this system."
            return
        }

        do {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: pythonPath)
            proc.arguments = ["-m", "backend.server", "--host", "127.0.0.1", "--port", "\(port)"]
            proc.currentDirectory = URL(fileURLWithPath: projectRoot())
            proc.standardOutput = FileHandle()
            proc.standardError = FileHandle()
            try proc.launch()
            process = proc
            isRunning = true
        } catch {
            error = "Failed to launch backend: \(error.localizedDescription)"
        }
    }

    /// Stop the backend process.
    func stopBackend() {
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        isRunning = false
    }

    private func projectRoot() -> String {
        let appDir = Bundle.main.bundlePath
        if appDir.contains(".app") {
            // .app/Contents/Resources/backend -> project root is 3 levels up from Resources
            return appDir.components(separatedBy: "/").dropLast(4).joined(separator: "/") + "/"
        } else {
            let binaryPath = Bundle.main.bundleURL.path
            let parts = binaryPath.components(separatedBy: "/")
            // build/Release/MoshiVoiceApp -> project root is 3 levels up
            return parts.dropLast(3).joined(separator: "/") + "/"
        }
    }

    private func findPython() -> String? {
        let candidates = [
            "/usr/local/bin/python3.12",
            "/usr/local/bin/python3.11",
            "/usr/local/bin/python3.10",
            "/opt/homebrew/bin/python3.12",
            "/opt/homebrew/bin/python3.11",
            "/opt/homebrew/bin/python3.10",
            "/usr/bin/python3"
        ]
        for path in candidates {
            if FileManager.default.isFile(atPath: path) {
                return path
            }
        }
        // Try to find via `which`
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/which")
        p.arguments = ["python3"]
        p.standardOutput = Pipe()
        try? p.run()
        if let output = String(data: p.standardOutput!.fileHandleForReading.readDataToEndOfStream(), encoding: .utf8)?.trimmingCharacters(in: .whitespaces) {
            if FileManager.default.isFile(atPath: output) { return output }
        }
        return nil
    }
}
