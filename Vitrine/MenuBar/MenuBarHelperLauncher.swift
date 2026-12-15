import AppKit
import Security
import os

/// Owns the lifecycle of the minimal process that paints Vitrine's menu-bar item.
///
/// The helper executable lives inside the app bundle and inherits the app sandbox. A
/// separate process identity is required because Control Center can block every status
/// item owned by the main bundle while leaving the app running. The helper owns no user
/// data and self-exits when its exact containing Vitrine process disappears.
enum MenuBarHelperLauncher {
    static let executableName = MenuBarHelperContract.executableName

    /// Internal so tests can stand in a finished process.
    static var launchedProcess: Process?
    private static var sessionToken: String?
    private static var onTerminationHandler: (@MainActor @Sendable () -> Void)?

    /// Sandbox inheritance requires the parent and child to carry the same real
    /// signing team. Ad-hoc source builds have no team identifier, so launching the
    /// inherited-sandbox helper would trap in libsecinit before `main`; those builds
    /// deliberately keep the in-process status item instead.
    static var canLaunchInCurrentBundle: Bool {
        guard let executableURL else { return false }
        return signaturesPermitSandboxInheritance(
            appTeamIdentifier: signingTeamIdentifier(at: Bundle.main.bundleURL),
            helperTeamIdentifier: signingTeamIdentifier(at: executableURL))
    }

    static func signaturesPermitSandboxInheritance(
        appTeamIdentifier: String?, helperTeamIdentifier: String?
    ) -> Bool {
        guard
            let appTeamIdentifier,
            !appTeamIdentifier.isEmpty,
            let helperTeamIdentifier,
            !helperTeamIdentifier.isEmpty
        else { return false }
        return appTeamIdentifier == helperTeamIdentifier
    }

    @discardableResult
    static func launch(onTermination: (@MainActor @Sendable () -> Void)? = nil) -> Bool {
        if let onTermination { onTerminationHandler = onTermination }
        if launchedProcess?.isRunning == true { return true }
        // NSWorkspace can drop the helper before Process records its exit, so the
        // caller's earlier check may have missed an unplaced report.
        guard !helperReportedUnplaced, let executableURL else { return false }

        let preservedHandler = onTerminationHandler
        stop()
        onTerminationHandler = preservedHandler

        let process = Process()
        process.executableURL = executableURL
        let token = UUID().uuidString
        process.arguments = [
            String(ProcessInfo.processInfo.processIdentifier),
            token,
        ]
        process.terminationHandler = { finished in
            let finishedPID = finished.processIdentifier
            Task { @MainActor in
                guard launchedProcess?.processIdentifier == finishedPID else { return }
                onTerminationHandler?()
            }
        }
        do {
            try process.run()
            launchedProcess = process
            sessionToken = token
            return true
        } catch {
            process.terminationHandler = nil
            launchedProcess = nil
            sessionToken = nil
            Log.app.error(
                "Could not launch the menu-bar helper: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }

    static func stop() {
        onTerminationHandler = nil
        launchedProcess?.terminationHandler = nil
        if launchedProcess?.isRunning == true { launchedProcess?.terminate() }
        launchedProcess = nil
        sessionToken = nil
    }

    /// Whether the last helper exited because Control Center never placed its icon.
    static var helperReportedUnplaced: Bool {
        guard let process = launchedProcess, !process.isRunning else { return false }
        return process.terminationReason == .exit
            && process.terminationStatus == MenuBarHelperContract.unplacedExitStatus
    }

    static func isHelperRunning() -> Bool {
        guard
            let process = launchedProcess,
            process.isRunning,
            runningHelpers.contains(where: { $0.processIdentifier == process.processIdentifier })
        else { return false }
        return true
    }

    static func validates(_ anchor: MenuBarAnchor) -> Bool {
        guard
            anchor.appProcessID == ProcessInfo.processInfo.processIdentifier,
            anchor.sessionToken == sessionToken,
            anchor.helperProcessID == launchedProcess?.processIdentifier
        else { return false }
        return runningHelpers.contains { $0.processIdentifier == anchor.helperProcessID }
    }

    private static var executableURL: URL? {
        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else {
            return nil
        }
        let url = directory.appendingPathComponent(executableName, isDirectory: false)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private static func signingTeamIdentifier(at url: URL) -> String? {
        var staticCode: SecStaticCode?
        guard
            SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode)
                == errSecSuccess,
            let staticCode
        else { return nil }

        var information: CFDictionary?
        guard
            SecCodeCopySigningInformation(
                staticCode,
                SecCSFlags(rawValue: kSecCSSigningInformation),
                &information) == errSecSuccess,
            let dictionary = information as? [String: Any]
        else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private static var runningHelpers: [NSRunningApplication] {
        let currentProcessID = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.filter { application in
            application.processIdentifier != currentProcessID
                && application.executableURL?.lastPathComponent == executableName
                && application.bundleURL?.standardizedFileURL
                    == Bundle.main.bundleURL.standardizedFileURL
        }
    }
}

/// Control Center can be slow right after login or wake, so an unplaced verdict earns the
/// helper exactly one more launch per session.
struct MenuBarHelperRetryPolicy {
    private(set) var isSpent = false

    mutating func takeRetry() -> Bool {
        guard !isSpent else { return false }
        isSpent = true
        return true
    }
}

/// Bounds consecutive helper launch or crash retries so a moved bundle or crashing child
/// settles on the in-process status item instead of spinning a permanent 2-second loop.
struct MenuBarHelperCrashPolicy {
    static let maxRapidFailures = 3
    static let healthyWindow: TimeInterval = 30

    private(set) var consecutiveFailures = 0
    private var lastHealthyAt: Date?

    /// Notes that the helper came up. Failures are forgiven only once it then stays up for
    /// `healthyWindow`, so a helper that crashes seconds after launch still hits the cap.
    mutating func recordHealthy(at now: Date = Date()) {
        lastHealthyAt = now
    }

    mutating func takeFailureRetry(at now: Date = Date()) -> Bool {
        if let healthy = lastHealthyAt, now.timeIntervalSince(healthy) >= Self.healthyWindow {
            consecutiveFailures = 0
        }
        lastHealthyAt = nil
        consecutiveFailures += 1
        return consecutiveFailures <= Self.maxRapidFailures
    }

    mutating func reset() {
        consecutiveFailures = 0
        lastHealthyAt = nil
    }
}
