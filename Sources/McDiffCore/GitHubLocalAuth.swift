import Foundation
import Darwin

/// Only the choice of sign-in method is durable. GitHub CLI owns its credentials.
public struct GitHubLocalAuth: Sendable {
    enum Choice: String { case automatic, local, signedOut }
    let choice: @Sendable () -> Choice
    let remember: @Sendable (Choice) -> Void
    let credential: @Sendable () async throws -> (token: String, method: GitHubUser.SignInMethod)?

    public static let system = GitHubLocalAuth(
        choice: { Choice(rawValue: UserDefaults.standard.string(forKey: "githubSignInMethod") ?? "") ?? .automatic },
        remember: { UserDefaults.standard.set($0.rawValue, forKey: "githubSignInMethod") },
        credential: {
            let environment = ProcessInfo.processInfo.environment
            for key in ["GH_TOKEN", "GITHUB_TOKEN"] {
                if let value = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                    return (value, .environment)
                }
            }
            // Finder launches don't inherit shell PATH. Never search a checkout for executables.
            let paths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh", "/usr/bin/gh"]
            guard let executable = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }
            let token = try await Task.detached {
                try readToken(executable: executable)
            }.value
            return token.map { ($0, .githubCLI) }
        }
    )

    // ProcessRunner captures output in temporary files and includes it in errors.
    // Keep this small, sensitive response in a pipe, with no diagnostic capture.
    static func readToken(executable: String) throws -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["auth", "token", "--hostname", "github.com"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        var environment = ProcessInfo.processInfo.environment
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_DEBUG"] = ""
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        do { try process.run() }
        catch { throw GitHubError.credentials("Couldn’t start GitHub CLI. Check your gh installation or sign in with a code.") }
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            throw GitHubError.credentials("GitHub CLI timed out. Check gh auth status or sign in with a code.")
        }
        guard process.terminationStatus == 0,
              let data = try output.fileHandleForReading.read(upToCount: 4096),
              data.count < 4096, let text = String(data: data, encoding: .utf8) else { return nil }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }
}
