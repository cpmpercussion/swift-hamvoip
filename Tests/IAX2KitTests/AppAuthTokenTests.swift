// SPDX-License-Identifier: Apache-2.0

import XCTest
import IAX2Kit

/// IAX-14: requesting an App Authentication token (ASL002). Canned bodies only;
/// nothing here makes a request (AU-5).
final class AppAuthTokenTests: XCTestCase {
    private let hex = String(repeating: "0a1b2c3d", count: 8)
    private let clientID = UUID(uuidString: "6F9619FF-8B86-4D01-B42D-00CF4FC964FF")!

    private func parse(_ json: String, statusCode: Int = 200) throws -> AppAuthToken {
        try AllStarLinkAppAuth.parse(Data(json.utf8), statusCode: statusCode)
    }

    private func assertMalformed(_ json: String, line: UInt = #line) {
        XCTAssertThrowsError(try parse(json), line: line) { error in
            guard case .malformedResponse(let detail) = error as? AppAuthError else {
                return XCTFail("expected .malformedResponse, got \(error)", line: line)
            }
            XCTAssertFalse(detail.contains(hex), "the error must not carry the token", line: line)
        }
    }

    // MARK: What the call presents

    func testCallingNameIsTheTokenThenTheCallsignInUpperCase() {
        XCTAssertEqual(AppAuthToken(hex).callingName(callsign: "vk1xyz"), "\(hex)/VK1XYZ")
    }

    /// Through the destination, because that is where a name could be altered.
    func testCallingNameReachesTheCallRequestUnaltered() {
        let name = AppAuthToken(hex).callingName(callsign: "VK1XYZ")
        let request = IAX2Destination(
            host: "192.0.2.1", callsign: "VK1XYZ", username: "allstar-public",
            secret: "allstar", node: "s", callingNumber: "2000", callingName: name
        ).callRequest
        XCTAssertEqual(request.callingName, "\(hex)/VK1XYZ")
        XCTAssertEqual(request.callingNumber, "2000")
    }

    func testDescriptionDoesNotContainTheToken() {
        XCTAssertFalse("\(AppAuthToken(hex))".contains(hex))
    }

    // MARK: The request

    func testRequestBodyUsesTheExactFieldNames() throws {
        let awkward = #"a"b\c{}"#
        let data = try AllStarLinkAppAuth.requestBody(
            callsign: "vk1xyz", password: awkward, clientID: clientID)
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [String: String])
        XCTAssertEqual(
            object,
            [
                "username": "VK1XYZ", "password": awkward,
                "client-id": "6f9619ff-8b86-4d01-b42d-00cf4fc964ff",
            ])
    }

    func testOnlyLettersAndDigitsAreAnAccountCallsign() {
        XCTAssertTrue(AllStarLinkAppAuth.isAccountCallsign("VK1XYZ"))
        for bad in ["", "VK1XYZ/P", "VK1XYZ-7", "VK1 XYZ", "VK1É", String(repeating: "A", count: 65)] {
            XCTAssertFalse(AllStarLinkAppAuth.isAccountCallsign(bad), bad)
        }
    }

    // MARK: The answer

    func testParsesASuccess() throws {
        let token = try parse(#"{"status":true,"auth-token":"\#(hex)","request-id":null}"#)
        XCTAssertEqual(token.value, hex)
    }

    /// A refusal is HTTP 200, so reading the status code alone would call it a
    /// success.
    func testStatusFalseIsARefusal() {
        XCTAssertThrowsError(try parse(#"{"status":false,"auth-token":null}"#)) {
            XCTAssertEqual($0 as? AppAuthError, .refused)
        }
    }

    func testStatusCodesThatAreNotAnAnswer() {
        let cases: [(Int, AppAuthError)] = [
            (400, .requestNotUnderstood), (429, .rateLimited), (503, .requestFailed("HTTP 503")),
        ]
        for (code, expected) in cases {
            XCTAssertThrowsError(
                try parse(#"{"status":false,"auth-token":null}"#, statusCode: code)
            ) {
                XCTAssertEqual($0 as? AppAuthError, expected)
            }
        }
    }

    func testUnusableAnswersAreMalformed() {
        assertMalformed("<html>sign in to the hotel wifi</html>")
        assertMalformed(#"{"auth-token":"\#(hex)"}"#)
        assertMalformed(#"{"status":true,"auth-token":null}"#)
        assertMalformed(#"{"status":true,"auth-token":""}"#)
        assertMalformed(#"{"status":true,"auth-token":"abc/VK1XYZ"}"#)
        assertMalformed(#"{"status":true,"auth-token":"\#(hex)0"}"#)
    }

    // MARK: What is refused before anything is sent

    private final class ForbiddenProtocol: URLProtocol {
        nonisolated(unsafe) static var wasUsed = false
        override class func canInit(with request: URLRequest) -> Bool {
            wasUsed = true
            return true  // and fail it here: declining would reach the network
        }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
        override func stopLoading() {}
    }

    func testNothingIsSentToAnInsecureEndpointOrForABadCallsign() async throws {
        ForbiddenProtocol.wasUsed = false
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ForbiddenProtocol.self]
        let session = URLSession(configuration: configuration)

        let attempts: [(String, String, AppAuthError)] = [
            ("http://example.invalid/", "VK1XYZ", .insecureEndpoint(scheme: "http")),
            ("https://example.invalid/", "VK1XYZ/P", .invalidCallsign),
        ]
        for (url, callsign, expected) in attempts {
            let source = AllStarLinkAppAuth(
                url: try XCTUnwrap(URL(string: url)), session: session)
            do {
                _ = try await source.token(
                    callsign: callsign, password: "hunter2", clientID: clientID)
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? AppAuthError, expected)
            }
        }
        XCTAssertFalse(ForbiddenProtocol.wasUsed, "the password must not reach a URL loader")
    }

    func testEndpointIsTheOneInTheStandard() {
        XCTAssertEqual(
            AllStarLinkAppAuth.endpoint.absoluteString,
            "https://api.allstarlink.org/v1/appauth/request")
    }
}
