// SPDX-License-Identifier: Apache-2.0

import Foundation

// MARK: - The token

/// An AllStarLink App Authentication token: what an app presents to a node
/// under ASL002, the standard that replaces Web Transceiver's login.
///
/// **It admits one call.** The node's check consumes it whatever the outcome,
/// so fetch one for each connection and never store it. An unused token
/// expires after a day.
public struct AppAuthToken: Sendable, Equatable, Hashable, CustomStringConvertible {
    /// The token as AllStarLink returned it. A call presents
    /// ``callingName(callsign:)``, not this on its own.
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    /// The CALLING NAME (RFC 5456 §8.6.4) a call presents: `TOKEN/CALLSIGN`,
    /// with the callsign in upper case and the token unaltered.
    ///
    /// - Parameter callsign: the account the token was issued to. The node
    ///   refuses any other.
    public func callingName(callsign: String) -> String {
        "\(value)/\(callsign.uppercased())"
    }

    /// Redacted, so that a token does not reach a log by interpolation.
    public var description: String { "AppAuthToken(<\(value.count) chars redacted>)" }
}

// MARK: - Errors

/// Why requesting an App Authentication token failed.
public enum AppAuthError: Error, Equatable, CustomStringConvertible {
    /// The callsign is not 1 to 64 ASCII letters and digits, which ASL002
    /// requires of an account name. Nothing was sent.
    case invalidCallsign

    /// AllStarLink answered `status: false`. It gives no reason: a wrong
    /// password, an inactive account and a callsign that has not been validated
    /// are all this.
    case refused

    /// HTTP 429. Carrying on regardless gets the address blocked for minutes, so
    /// a caller must not retry this by itself.
    case rateLimited

    /// HTTP 400: the body was not one the endpoint could read, which from this
    /// client means the endpoint has changed.
    case requestNotUnderstood

    /// The answer was not the JSON ASL002 describes. Never contains a token.
    case malformedResponse(String)

    /// The request did not complete, or drew some other HTTP error.
    case requestFailed(String)

    /// The endpoint was not HTTPS, so nothing was sent.
    case insecureEndpoint(scheme: String)

    public var description: String {
        switch self {
        case .invalidCallsign:
            return
                "an AllStarLink account callsign is letters and digits only, with no suffix; "
                + "nothing was sent"
        case .refused:
            return
                "AllStarLink refused the login. It does not say why: the callsign or portal "
                + "password may be wrong, or the account may not be active with a validated "
                + "callsign"
        case .rateLimited:
            return "AllStarLink is refusing logins for now because there were too many; wait "
                + "several minutes"
        case .requestNotUnderstood:
            return "AllStarLink could not read the login request, which from this client means "
                + "the login endpoint has changed"
        case .malformedResponse(let detail):
            return "AllStarLink's answer was not the expected JSON: \(detail)"
        case .requestFailed(let detail):
            return "could not reach the AllStarLink login endpoint: \(detail)"
        case .insecureEndpoint(let scheme):
            return
                "refusing to send a portal password to a \(scheme):// endpoint; it must be "
                + "https://, and nothing was sent"
        }
    }
}

// MARK: - The seam

/// Where an App Authentication token comes from. A protocol so that no test
/// needs the network (AU-5).
public protocol AppAuthTokenSource: Sendable {
    /// Requests a token for one connection.
    ///
    /// - Parameters:
    ///   - callsign: the account's callsign.
    ///   - password: the **portal** password, not a node secret.
    ///   - clientID: a random UUID made once for each installation and kept.
    ///     AllStarLink uses it for rate limiting; it identifies nobody.
    /// - Throws: ``AppAuthError``, or `CancellationError` if the task was
    ///   cancelled.
    func token(callsign: String, password: String, clientID: UUID) async throws -> AppAuthToken
}

// MARK: - The AllStarLink implementation

/// Requests a token from AllStarLink's API, as ASL002 describes
/// (`docs/CLI.md` §11.1).
public struct AllStarLinkAppAuth: AppAuthTokenSource {
    /// ASL002's token request endpoint.
    public static let endpoint = URL(string: "https://api.allstarlink.org/v1/appauth/request")!

    private let url: URL
    private let timeout: TimeInterval
    private let session: URLSession

    public init(
        url: URL = AllStarLinkAppAuth.endpoint,
        timeout: TimeInterval = 15,
        session: URLSession = .shared
    ) {
        self.url = url
        self.timeout = timeout
        self.session = session
    }

    public func token(
        callsign: String, password: String, clientID: UUID
    ) async throws -> AppAuthToken {
        // The request carries a password, so there is no opt-out.
        guard AllStarLinkPortalTokenFetcher.isPermittedEndpoint(url) else {
            throw AppAuthError.insecureEndpoint(scheme: url.scheme ?? "none")
        }
        guard Self.isAccountCallsign(callsign) else { throw AppAuthError.invalidCallsign }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // A cached answer would be a token that has already been used.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpBody = try Self.requestBody(
            callsign: callsign, password: password, clientID: clientID)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // Cancelling is the operator's doing, not a fault to report.
            if Task.isCancelled { throw CancellationError() }
            throw AppAuthError.requestFailed(
                (error as? URLError)?.localizedDescription ?? String(describing: error))
        }
        return try Self.parse(data, statusCode: (response as? HTTPURLResponse)?.statusCode ?? 200)
    }

    // MARK: The wire format, without the wire

    /// Whether ASL002 allows this as an account name.
    public static func isAccountCallsign(_ callsign: String) -> Bool {
        (1...64).contains(callsign.utf8.count)
            && callsign.unicodeScalars.allSatisfy {
                $0.isASCII && CharacterSet.alphanumerics.contains($0)
            }
    }

    /// Encodes the request body.
    public static func requestBody(
        callsign: String, password: String, clientID: UUID
    ) throws -> Data {
        struct Body: Encodable {
            let username: String
            let password: String
            let clientID: String

            enum CodingKeys: String, CodingKey {
                case username, password
                case clientID = "client-id"
            }
        }
        do {
            return try JSONEncoder().encode(
                Body(
                    username: callsign.uppercased(), password: password,
                    clientID: clientID.uuidString.lowercased()))
        } catch {
            throw AppAuthError.requestFailed("could not encode the login request: \(error)")
        }
    }

    /// Reads a response. A refusal arrives as HTTP 200 with `status: false`, so
    /// the body decides and the status code only catches the exceptions.
    public static func parse(_ data: Data, statusCode: Int) throws -> AppAuthToken {
        switch statusCode {
        case 200 ..< 300: break
        case 400: throw AppAuthError.requestNotUnderstood
        case 429: throw AppAuthError.rateLimited
        default: throw AppAuthError.requestFailed("HTTP \(statusCode)")
        }

        struct Response: Decodable {
            let status: Bool
            let authToken: String?

            enum CodingKeys: String, CodingKey {
                case status
                case authToken = "auth-token"
            }
        }
        guard let body = try? JSONDecoder().decode(Response.self, from: data) else {
            throw AppAuthError.malformedResponse("\(data.count) bytes that did not decode")
        }
        guard body.status else { throw AppAuthError.refused }

        // The node splits CALLING NAME at the first `/`, so a token holding one
        // could never be accepted. 64 characters is ASL002's limit on any string,
        // and keeps CALLING NAME within its own 255 bytes.
        guard let token = body.authToken, (1...64).contains(token.utf8.count),
            !token.contains(where: { $0 == "/" || $0.isWhitespace })
        else {
            throw AppAuthError.malformedResponse("status true with no usable token")
        }
        return AppAuthToken(token)
    }
}
