// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import hamvoip_cli

/// ASL002 wants one client ID for each installation, not one for each request.
final class AppTokenCommandTests: XCTestCase {
    func testTheClientIDIsMadeOnceAndKept() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let environment = ["XDG_CONFIG_HOME": directory.path]

        let first = AppTokenCommand.clientID(environment: environment)
        XCTAssertTrue(first.isSaved)
        XCTAssertEqual(AppTokenCommand.clientID(environment: environment).id, first.id)
    }

    func testAnIDThatCannotBeSavedIsReported() {
        XCTAssertFalse(AppTokenCommand.clientID(environment: [:]).isSaved)
    }
}
