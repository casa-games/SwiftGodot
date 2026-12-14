import Foundation

struct RunnerFailure: Error, CustomStringConvertible {
    let description: String

    init(_ message: String) { description = message }
}

/// Keep the import and the game process independent. Their exit codes and
/// diagnostics describe different phases, even when both use the same project.
enum EnginePhase: String {
    case setup, test

    func run(executable: URL, project: URL, home: URL, allowed: [String: Int] = [:]) throws -> String {
        let process = Process()
        process.executableURL = executable
        process.currentDirectoryURL = project
        process.environment = ProcessInfo.processInfo.environment.merging([
            "HOME": home.path, "CFFIXED_USER_HOME": home.path,
            "XDG_CONFIG_HOME": home.appending(path: "config").path,
            "XDG_DATA_HOME": home.appending(path: "data").path,
            "XDG_CACHE_HOME": home.appending(path: "cache").path,
        ]) { _, isolated in isolated }
        process.arguments = ["--headless", self == .setup ? "--import" : "--verbose", "--path", project.path]

        // A shared file avoids blocking either pipe on a verbose run.
        let url = home.appending(path: "\(rawValue).log")
        try Data().write(to: url)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        process.standardOutput = output
        process.standardError = output
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        let timedOut = finished.wait(timeout: .now() + 180) == .timedOut
        if timedOut {
            process.terminate()
            #if os(macOS)
            if finished.wait(timeout: .now() + 5) == .timedOut && process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            #endif
        }
        process.waitUntilExit()
        let data = try Data(contentsOf: url)
        FileHandle.standardOutput.write(data)
        guard !timedOut else { throw RunnerFailure("Godot \(rawValue) timed out") }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let reason = process.terminationReason == .exit ? "exit" : "signal"
            throw RunnerFailure("Godot \(rawValue) failed (\(reason) \(process.terminationStatus))")
        }

        let log = String(decoding: data, as: UTF8.self)
        // Only the test process deliberately exercises invalid engine inputs.
        // Bound each known diagnostic by its reviewed full-suite count.
        let fatal = ["ERROR:", "WARNING:", "handle_crash:", "BACKTRACE", "AddressSanitizer:",
                     "runtime error:", "GodotMainActor:", "ObjectDB instances leaked",
                     "Orphan StringName:", "unclaimed string names at exit"]
        var budget = allowed
        for line in log.split(whereSeparator: \.isNewline).map(String.init) {
            if let remaining = budget[line], remaining > 0 {
                budget[line] = remaining - 1
                continue
            }
            if fatal.contains(where: { line.contains($0) }) {
                throw RunnerFailure("Unexpected Godot \(rawValue) diagnostic: \(line)")
            }
        }
        return log
    }
}
