import Foundation
import IOKit.pwr_mgt
import os

private let redBullLogger = Logger(subsystem: "com.dotfiles.core", category: "RedBull")

public enum RedBullError: LocalizedError, Equatable, Sendable {
    case cancelledByUser
    case commandFailed(String)
    case invalidUsername

    public var errorDescription: String? {
        switch self {
        case .cancelledByUser:
            return "Administrator authentication was cancelled."
        case .commandFailed(let message):
            return "Red Bull mode failed: \(message)"
        case .invalidUsername:
            return "Could not determine a valid macOS username for sudoers rule."
        }
    }
}

public struct RedBullProcessResult: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Non-blocking process execution utilities for Red Bull power management.
public enum RedBullProcessRunner {
    public static func runSync(
        executable: String,
        arguments: [String]
    ) -> RedBullProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return RedBullProcessResult(exitCode: 127, stdout: "", stderr: error.localizedDescription)
        }

        let group = DispatchGroup()
        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box()
        let errBox = Box()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        return RedBullProcessResult(
            exitCode: process.terminationStatus,
            stdout: String(data: outBox.data, encoding: .utf8) ?? "",
            stderr: String(data: errBox.data, encoding: .utf8) ?? ""
        )
    }

    public static func run(
        executable: String,
        arguments: [String]
    ) async -> RedBullProcessResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = runSync(executable: executable, arguments: arguments)
                continuation.resume(returning: result)
            }
        }
    }

    public static func runWithAdminPrivilegesSync(shellCommand: String) -> RedBullProcessResult {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        return runSync(executable: "/usr/bin/osascript", arguments: ["-e", script])
    }

    public static func runWithAdminPrivileges(shellCommand: String) async -> RedBullProcessResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = runWithAdminPrivilegesSync(shellCommand: shellCommand)
                continuation.resume(returning: result)
            }
        }
    }

    public static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Optional locked-down root helper (`/usr/local/libexec/core-redbull-helper`) and scoped sudoers rule
/// (`/etc/sudoers.d/core-redbull`) allowing instant zero-prompt Red Bull toggles and quit cleanup.
public enum RedBullHelperInstaller {
    public static let helperPath = "/usr/local/libexec/core-redbull-helper"
    public static let sudoersPath = "/etc/sudoers.d/core-redbull"
    public static let helperVersion = "1"

    public static func isInstalled() -> Bool {
        guard FileManager.default.isExecutableFile(atPath: helperPath) else { return false }
        let result = RedBullProcessRunner.runSync(
            executable: "/usr/bin/sudo",
            arguments: ["-n", helperPath, "version"]
        )
        guard result.exitCode == 0 else { return false }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == helperVersion
    }

    public static func renderHelperScript() -> String {
        """
        #!/bin/sh
        # Core Red Bull locked-down power helper (v\(helperVersion))
        # Owned by root:wheel (0755). Strictly limited to toggling pmset disablesleep.
        set -eu

        export LC_ALL=C
        export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

        cmd="${1:-}"
        case "$cmd" in
            version)
                echo "\(helperVersion)"
                ;;
            status)
                exec /usr/bin/pmset -g
                ;;
            on)
                exec /usr/bin/pmset -a disablesleep 1
                ;;
            off)
                exec /usr/bin/pmset -a disablesleep 0
                ;;
            *)
                echo "Unsupported command" >&2
                exit 2
                ;;
        esac
        """
    }

    public static func renderSudoersRule(username: String) throws -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        guard !username.isEmpty, username.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw RedBullError.invalidUsername
        }
        return "\(username) ALL=(root) NOPASSWD: \(helperPath)\n"
    }

    public static func install(username: String = NSUserName()) async throws {
        let helperScript = renderHelperScript()
        let sudoersRule = try renderSudoersRule(username: username)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("core-redbull-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let tmpHelper = tempDir.appendingPathComponent("core-redbull-helper")
        let tmpSudoers = tempDir.appendingPathComponent("core-redbull.sudoers")
        try Data(helperScript.utf8).write(to: tmpHelper)
        try Data(sudoersRule.utf8).write(to: tmpSudoers)

        let q = RedBullProcessRunner.shellSingleQuote
        let shellCommand = """
        set -e
        /bin/mkdir -p /usr/local/libexec /etc/sudoers.d
        /usr/bin/install -o root -g wheel -m 0755 \(q(tmpHelper.path)) \(q(helperPath))
        /usr/sbin/visudo -cf \(q(tmpSudoers.path)) >/dev/null
        /usr/bin/install -o root -g wheel -m 0440 \(q(tmpSudoers.path)) \(q(sudoersPath))
        """

        let result = await RedBullProcessRunner.runWithAdminPrivileges(shellCommand: shellCommand)
        if result.exitCode != 0 {
            throw Self.classifyAdminError(result)
        }
    }

    public static func uninstall() async throws {
        let q = RedBullProcessRunner.shellSingleQuote
        let shellCommand = """
        set -e
        /bin/rm -f \(q(sudoersPath)) \(q(helperPath))
        """
        let result = await RedBullProcessRunner.runWithAdminPrivileges(shellCommand: shellCommand)
        if result.exitCode != 0 {
            throw Self.classifyAdminError(result)
        }
    }

    fileprivate static func classifyAdminError(_ result: RedBullProcessResult) -> RedBullError {
        let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if msg.localizedCaseInsensitiveContains("User canceled") || msg.contains("-128") {
            return .cancelledByUser
        }
        return .commandFailed(msg.isEmpty ? "Exit status \(result.exitCode)" : msg)
    }
}

public protocol RedBullPowerBackend: Sendable {
    func readSleepDisabled() -> Bool?
    func setSleepDisabled(_ disabled: Bool) async -> Result<Void, RedBullError>
    func setSleepDisabledSyncForQuit(_ disabled: Bool) -> Result<Void, RedBullError>
    @discardableResult func acquireSleepAssertions() -> Bool
    func releaseSleepAssertions()
    func isSeamlessHelperInstalled() -> Bool
}

public final class LiveRedBullPowerBackend: RedBullPowerBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var systemAssertionID: IOPMAssertionID = 0
    private var displayAssertionID: IOPMAssertionID = 0
    private var hasSystemAssertion = false
    private var hasDisplayAssertion = false

    public init() {}

    deinit {
        releaseSleepAssertions()
    }

    /// Parses `SleepDisabled` (0 or 1) from `pmset -g` output.
    public static func parseSleepDisabled(from pmsetOutput: String) -> Bool? {
        for rawLine in pmsetOutput.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("SleepDisabled") else { continue }
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2, parts[0] == "SleepDisabled" else { continue }
            if parts[1] == "1" { return true }
            if parts[1] == "0" { return false }
        }
        return nil
    }

    public func readSleepDisabled() -> Bool? {
        let res = RedBullProcessRunner.runSync(executable: "/usr/bin/pmset", arguments: ["-g"])
        guard res.exitCode == 0 else { return nil }
        return Self.parseSleepDisabled(from: res.stdout)
    }

    public func isSeamlessHelperInstalled() -> Bool {
        RedBullHelperInstaller.isInstalled()
    }

    public func setSleepDisabled(_ disabled: Bool) async -> Result<Void, RedBullError> {
        if readSleepDisabled() == disabled {
            return .success(())
        }
        let result: RedBullProcessResult
        if isSeamlessHelperInstalled() {
            result = await RedBullProcessRunner.run(
                executable: "/usr/bin/sudo",
                arguments: ["-n", RedBullHelperInstaller.helperPath, disabled ? "on" : "off"]
            )
        } else {
            let cmd = "/usr/bin/pmset -a disablesleep \(disabled ? 1 : 0)"
            result = await RedBullProcessRunner.runWithAdminPrivileges(shellCommand: cmd)
        }
        if result.exitCode != 0 {
            return .failure(RedBullHelperInstaller.classifyAdminError(result))
        }
        if let verified = readSleepDisabled(), verified != disabled {
            return .failure(.commandFailed("macOS reported SleepDisabled=\(verified ? 1 : 0) after update."))
        }
        return .success(())
    }

    public func setSleepDisabledSyncForQuit(_ disabled: Bool) -> Result<Void, RedBullError> {
        if readSleepDisabled() == disabled {
            return .success(())
        }
        let result: RedBullProcessResult
        if isSeamlessHelperInstalled() {
            result = RedBullProcessRunner.runSync(
                executable: "/usr/bin/sudo",
                arguments: ["-n", RedBullHelperInstaller.helperPath, disabled ? "on" : "off"]
            )
        } else {
            let cmd = "/usr/bin/pmset -a disablesleep \(disabled ? 1 : 0)"
            result = RedBullProcessRunner.runWithAdminPrivilegesSync(shellCommand: cmd)
        }
        if result.exitCode != 0 {
            return .failure(RedBullHelperInstaller.classifyAdminError(result))
        }
        return .success(())
    }

    @discardableResult
    public func acquireSleepAssertions() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let reason = "Core Red Bull Mode" as CFString
        var ok = true

        if !hasSystemAssertion {
            var id: IOPMAssertionID = 0
            let kr = IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &id
            )
            if kr == kIOReturnSuccess {
                systemAssertionID = id
                hasSystemAssertion = true
            } else {
                redBullLogger.error("Failed to create system sleep assertion: \(kr, privacy: .public)")
                ok = false
            }
        }

        if !hasDisplayAssertion {
            var id: IOPMAssertionID = 0
            let kr = IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &id
            )
            if kr == kIOReturnSuccess {
                displayAssertionID = id
                hasDisplayAssertion = true
            } else {
                redBullLogger.error("Failed to create display sleep assertion: \(kr, privacy: .public)")
                ok = false
            }
        }

        return ok
    }

    public func releaseSleepAssertions() {
        lock.lock()
        defer { lock.unlock() }

        if hasSystemAssertion {
            IOPMAssertionRelease(systemAssertionID)
            systemAssertionID = 0
            hasSystemAssertion = false
        }
        if hasDisplayAssertion {
            IOPMAssertionRelease(displayAssertionID)
            displayAssertionID = 0
            hasDisplayAssertion = false
        }
    }
}

/// Coordinates Red Bull keep-awake + lid-close-ignore mode across IOKit assertions and `pmset disablesleep`.
@MainActor
public final class RedBullController {
    private let backend: any RedBullPowerBackend

    public private(set) var isEnabled: Bool = false
    public private(set) var isTransitioning: Bool = false
    public private(set) var isSeamlessHelperInstalled: Bool = false
    public var onStateChanged: ((Bool) -> Void)?

    public init(backend: any RedBullPowerBackend = LiveRedBullPowerBackend()) {
        self.backend = backend
    }

    /// Reads live system `SleepDisabled` and seamless helper state, reconciling IOKit assertions.
    public func refreshFromSystem() {
        let helperReady = backend.isSeamlessHelperInstalled()
        isSeamlessHelperInstalled = helperReady

        guard let sleepDisabled = backend.readSleepDisabled() else { return }
        if sleepDisabled {
            _ = backend.acquireSleepAssertions()
        } else {
            backend.releaseSleepAssertions()
        }
        if isEnabled != sleepDisabled {
            isEnabled = sleepDisabled
            onStateChanged?(isEnabled)
        }
    }

    @discardableResult
    public func toggle() async -> Result<Bool, RedBullError> {
        await setEnabled(!isEnabled)
    }

    @discardableResult
    public func setEnabled(_ target: Bool) async -> Result<Bool, RedBullError> {
        guard !isTransitioning else {
            return .success(isEnabled)
        }
        isTransitioning = true
        defer { isTransitioning = false }

        if target {
            let res = await backend.setSleepDisabled(true)
            switch res {
            case .success:
                _ = backend.acquireSleepAssertions()
                isEnabled = true
                isSeamlessHelperInstalled = backend.isSeamlessHelperInstalled()
                onStateChanged?(true)
                redBullLogger.info("Red Bull mode enabled (sleep & lid-close disabled)")
                return .success(true)
            case .failure(let err):
                let actual = backend.readSleepDisabled() ?? false
                if !actual {
                    backend.releaseSleepAssertions()
                }
                isEnabled = actual
                onStateChanged?(isEnabled)
                redBullLogger.warning("Failed to enable Red Bull mode: \(err.localizedDescription, privacy: .public)")
                return .failure(err)
            }
        } else {
            backend.releaseSleepAssertions()
            let res = await backend.setSleepDisabled(false)
            switch res {
            case .success:
                isEnabled = false
                isSeamlessHelperInstalled = backend.isSeamlessHelperInstalled()
                onStateChanged?(false)
                redBullLogger.info("Red Bull mode disabled (normal sleep restored)")
                return .success(false)
            case .failure(let err):
                let actual = backend.readSleepDisabled() ?? true
                if actual {
                    _ = backend.acquireSleepAssertions()
                }
                isEnabled = actual
                onStateChanged?(isEnabled)
                redBullLogger.warning("Failed to disable Red Bull mode: \(err.localizedDescription, privacy: .public)")
                return .failure(err)
            }
        }
    }

    /// Automatically disables Red Bull mode when Core quits so the Mac never stays awake unexpectedly.
    public func restoreOnQuit() {
        guard isEnabled else {
            backend.releaseSleepAssertions()
            return
        }
        backend.releaseSleepAssertions()
        let res = backend.setSleepDisabledSyncForQuit(false)
        switch res {
        case .success:
            isEnabled = false
            redBullLogger.info("Clean quit restored normal macOS sleep (disablesleep 0)")
        case .failure(let err):
            redBullLogger.error("Clean quit failed to restore disablesleep 0: \(err.localizedDescription, privacy: .public)")
        }
    }
}
