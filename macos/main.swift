//
//  main.swift
//  vvhisper
//
//  Application entry point
//

import AppKit

// Developer check of the streaming dictation protocol; see SeedStreamVerifier.
if let index = CommandLine.arguments.firstIndex(of: "--verify-seed-stream"),
   CommandLine.arguments.indices.contains(index + 1) {
    SeedStreamVerifier.run(path: CommandLine.arguments[index + 1])
}

// Developer check of where the dictation cursor would stand in the focused editor; see CaretProbe.
if CommandLine.arguments.contains("--probe-caret") {
    CaretProbe.run()
}

// A macOS application's entry point runs on the process main thread. Make that
// executor contract explicit so the AppKit delegate remains main-actor isolated.
MainActor.assumeIsolated {
    // Acquire ownership before constructing the delegate or any hardware/input services.
    let ownership: SingleInstanceOwnership
    do {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("com.viberemote.app", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ownership = try SingleInstanceOwnership(url: directory.appendingPathComponent("instance.lock"))
        guard ownership.acquired else {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.viberemote.app")
                .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }?
                .activate(options: [])
            exit(0)
        }
    } catch {
        // Fail closed: never initialize duplicate services when ownership cannot be established.
        exit(1)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate

    // NSApplicationMain blocks for the app lifetime, retaining the local delegate.
    withExtendedLifetime(ownership) {
        _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
    }
}
