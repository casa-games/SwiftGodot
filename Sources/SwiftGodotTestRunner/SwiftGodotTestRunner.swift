import Foundation

@main
struct SwiftGodotTestRunner {
    static var files: FileManager { .default }
    static let root = URL(fileURLWithPath: files.currentDirectoryPath, isDirectory: true)
    static let products = ["SwiftGodotTestExtension", "SwiftGodot", "SwiftGodotRuntime"]

    static func executable(_ name: String) throws -> URL {
        #if os(Windows)
        let separator: Character = ";"
        let binary = name + ".exe"
        #else
        let separator: Character = ":"
        let binary = name
        #endif
        if name.contains("/") { return URL(fileURLWithPath: name).absoluteURL }
        for folder in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: separator) {
            let url = URL(fileURLWithPath: String(folder), isDirectory: true).appending(path: binary)
            if files.isExecutableFile(atPath: url.path) { return url.absoluteURL }
        }
        throw RunnerFailure("Missing \(name) on PATH")
    }

    static func buildProducts() throws -> URL {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--bin-path" {
            return URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        }
        guard CommandLine.arguments.count == 1 else {
            throw RunnerFailure("Usage: SwiftGodotTestRunner [--bin-path DIRECTORY]")
        }
        let swift = try executable("swift")
        for product in products {
            let process = Process()
            process.executableURL = swift
            process.arguments = ["build", "--force-resolved-versions", "--product", product]
            try process.run()
            process.waitUntilExit()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                throw RunnerFailure("Failed to build \(product)")
            }
        }
        // SwiftPM owns this link. Never guess a triple or select stale products by timestamp.
        return root.appending(path: ".build/debug")
    }

    static func stage(_ project: URL, productsAt bin: URL) throws {
        let fixture = root.appending(path: "Tests/SwiftGodotTestProject")
        let libraries = project.appending(path: "bin")
        let cache = project.appending(path: ".godot")
        try files.createDirectory(at: libraries, withIntermediateDirectories: true)
        try files.createDirectory(at: cache, withIntermediateDirectories: true)
        // Never copy a developer's editor cache, old results or old libraries.
        for file in ["project.godot", "main.tscn", "test_orchestrator.gd", "test_orchestrator.gd.uid",
                     "SwiftTests.gdextension", "SwiftTests.gdextension.uid"] {
            try files.copyItem(at: fixture.appending(path: file), to: project.appending(path: file))
        }
        for product in products {
            #if os(Windows)
            let name = "\(product).dll"
            #elseif os(Linux)
            let name = "lib\(product).so"
            #else
            let name = "lib\(product).dylib"
            #endif
            try files.copyItem(at: bin.appending(path: name), to: libraries.appending(path: name))
        }
        #if os(Windows)
        // LoadLibraryExW searches the extension directory for Swift runtime DLLs.
        let runtime = try executable("swift").deletingLastPathComponent()
        for url in try files.contentsOfDirectory(at: runtime, includingPropertiesForKeys: nil)
            where url.pathExtension.lowercased() == "dll" {
            try files.copyItem(at: url, to: libraries.appending(path: url.lastPathComponent))
        }
        #endif
        // Godot 4.8 can crash on cold discovery of this extension. Register
        // just this fixture's extension before doing a real editor import.
        try "res://SwiftTests.gdextension\n".write(to: cache.appending(path: "extension_list.cfg"),
                                                   atomically: true, encoding: .utf8)
    }

    static func verify() throws {
        let bin = try buildProducts()
        let env = ProcessInfo.processInfo.environment
        let engine = try executable(env["GODOT_BIN"] ?? "godot")
        let scratch = files.temporaryDirectory.appending(path: "SwiftGodotTests-\(UUID())")
        let project = scratch.appending(path: "project")
        let home = scratch.appending(path: "home")
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: scratch) }
        try stage(project, productsAt: bin)
        let results = project.appending(path: "test_results.json")
        _ = try EnginePhase.setup.run(executable: engine, project: project, home: home)
        guard !files.fileExists(atPath: results.path) else {
            throw RunnerFailure("Stale results before test execution")
        }
        let budget = root.appending(path: "Tests/engine-diagnostics.json")
        let allowed = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: budget))
        let log = try EnginePhase.test.run(executable: engine, project: project, home: home, allowed: allowed)
        guard files.fileExists(atPath: results.path) else { throw RunnerFailure("Missing test results") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let result = try decoder.decode(TestResults.self, from: Data(contentsOf: results))
        try result.validate(log: log)
        print("Verified \(result.summary.total) tests in \(result.suites.count) suites and clean Godot shutdown.")
    }

    static func main() {
        do {
            try verify()
        } catch {
            FileHandle.standardError.write(Data("SwiftGodotTestRunner failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
