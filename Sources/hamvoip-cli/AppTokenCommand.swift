// SPDX-License-Identifier: Apache-2.0

import ArgumentParser
import Foundation
import IAX2Kit

/// `hamvoip-cli app-token`: exchange an allstarlink.org portal login for an App
/// Authentication token, ready to present as `--calling-name`.
///
/// Only the `TOKEN/CALLSIGN` value goes to stdout, so it substitutes directly;
/// everything else goes to stderr.
struct AppTokenCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "app-token",
        abstract: "Fetch a one-use AllStarLink app token from your portal account.",
        discussion: """
            Reaches a node you have no credentials for, using your allstarlink.org \
            portal account. This is the first of two steps; `hamvoip-cli iax2` does the \
            second. docs/CLI.md section 11 is the full walkthrough.

            THE PASSWORD
              This is your allstarlink.org portal password, not a node secret. Do not
              pass it in argv: set ALLSTARLINK_PORTAL_PASSWORD, or supply nothing and
              type it at the prompt, where echo is disabled.

            THE TOKEN
              It admits one call, whether or not that call succeeds, so run this again
              before each one. What is printed is TOKEN/CALLSIGN. Pass all of it to
              `iax2` as --calling-name, never as --callsign.
            """)

    /// The file holding this installation's client ID.
    static let clientIDName = "ALLSTARLINK_CLIENT_ID"

    @Option(
        name: .long,
        help: ArgumentHelp(
            "Your allstarlink.org account callsign, with no suffix. Falls back to the "
                + "config file.",
            valueName: "callsign"))
    var callsign: String?

    @Option(
        name: .long,
        help: ArgumentHelp(
            "Portal password. Prefer $\(WebTransceiverTokenCommand.passwordEnvironmentVariable) "
                + "or the prompt: a password in argv is visible in `ps` and lands in your "
                + "shell history.",
            valueName: "password"))
    var password: String?

    func run() async throws {
        let callsign: String
        do {
            callsign = try ArgumentValidation.requireCallsign(
                try ConfigFile.requireCallsign(commandLineValue: self.callsign))
        } catch let error as CLIValidationError {
            throw ValidationError(error.description)
        }
        guard AllStarLinkAppAuth.isAccountCallsign(callsign) else {
            throw ValidationError("\(AppAuthError.invalidCallsign)")
        }

        let variable = WebTransceiverTokenCommand.passwordEnvironmentVariable
        let resolved = try SecretPrompt.resolve(
            commandLineValue: password,
            commandLineFlag: "--password",
            name: variable,
            promptText: "allstarlink.org portal password for \(callsign): ")
        guard !resolved.secret.isEmpty else {
            throw ValidationError(
                "no portal password supplied — set $\(variable), or run this from a terminal "
                    + "and type it at the prompt")
        }
        Self.note("Portal password from \(resolved.source).")

        let clientID = Self.clientID()
        if !clientID.isSaved {
            Self.note("NOTE: the client ID could not be saved, so the next run will use another.")
        }

        do {
            let token = try await AllStarLinkAppAuth().token(
                callsign: callsign, password: resolved.secret, clientID: clientID.id)
            print(token.callingName(callsign: callsign))
        } catch let error as AppAuthError {
            Self.note("FAILED: \(error)")
            throw ExitCode.failure
        }
    }

    /// This installation's client ID, made and saved on first use as ASL002
    /// requires.
    static func clientID(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> (id: UUID, isSaved: Bool) {
        if let saved = ConfigFile.read(clientIDName, environment: environment)
            .flatMap(UUID.init(uuidString:))
        {
            return (saved, true)
        }
        let made = UUID()
        guard let url = ConfigFile.url(for: clientIDName, environment: environment) else {
            return (made, false)
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("\(made.uuidString.lowercased())\n".utf8).write(to: url, options: .atomic)
            return (made, true)
        } catch {
            return (made, false)
        }
    }

    private static func note(_ text: String) {
        FileHandle.standardError.write(Data("\(text)\n".utf8))
    }
}
