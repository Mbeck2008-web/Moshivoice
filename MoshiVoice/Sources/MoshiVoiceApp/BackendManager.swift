import Foundation

class BackendManager: ObservableObject {
    @Published var isRunning = false
    @Published var error: String?
    @Published var isLaunching = false
    
    private var process: Process?
    
    func checkIfRunning() -> Bool {
        var paths = [
            "/Users/michaelbeck/.venv/bin/python",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "python3"
        ]
        
        for path in paths {
            if let fullPython = findExecutable(path) {
                let process = Process()
                process.launchPath = fullPython
                process.arguments = ["-c", "from backend.server import app; print('OK')"]
                let pipe = Pipe()
                process.standardOutput = pipe
                do {
                    try process.run()
                    process.waitUntilExit()
                    return process.terminationStatus == 0
                } catch {
                    return false
                }
            }
        }
        return false
    }
    
    func launchBackend() {
        guard let python = findExecutable("/Users/michaelbeck/.venv/bin/python") else {
            DispatchQueue.main.async {
                self.error = "Python not found in virtual environment"
            }
            return
        }
        
        isLaunching = true
        isRunning = true
        
        let process = Process()
        process.launchPath = python
        process.arguments = ["-m", "backend.server"]
        
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        
        do {
            try process.launch()
            self.process = process
            
            // Read output
            Task {
                var stdout = ""
                var stderr = ""
                stdoutPipe.fileHandleForReading.readableLineTimeout = 30
                stderrPipe.fileHandleForReading.readableLineTimeout = 30
                
                while true {
                    try? await Task.sleep(nanoseconds: 100_000_000) // 0.1s
                    if stdoutPipe.fileHandleForReading.isAtEnd {
                        stdout = try? stdoutPipe.fileHandleForReading.readToEnd() ?? ""
                    }
                    if stderrPipe.fileHandleForReading.isAtEnd {
                        stderr = try? stderrPipe.fileHandleForReading.readToEnd() ?? ""
                    }
                    if !stdout.isEmpty || !stderr.isEmpty {
                        print("[Backend] \(stderr)")
                    }
                    if process.terminationStatus != 0 {
                        break
                    }
                }
                
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.isLaunching = false
                    if process.terminationStatus != 0 {
                        self.error = "Backend crashed or exited"
                    }
                }
            }
        } catch {
            DispatchQueue.main.async {
                self.isRunning = false
                self.isLaunching = false
                self.error = "Failed to launch backend: \(error.localizedDescription)"
            }
        }
    }
    
    private func findExecutable(_ path: String) -> String? {
        let paths = [
            path,
            path.replacingOccurrences(of: "/python", with: "/python3"),
            path.replacingOccurrences(of: "/.venv/bin/python", with: "/.venv/bin/python3")
        ]
        
        for p in paths {
            if FileManager.default.fileExists(atPath: p) {
                return p
            }
        }
        return nil
    }
    
    func stopBackend() {
        process?.terminate()
        isRunning = false
        isLaunching = false
    }
}
