import XCTest

@testable import SensorCore

/// Regression test for the reference-counted C connection: releasing one
/// SMCClient must not close the connection other clients still use.
final class SMCClientTests: XCTestCase {
    func testSecondClientSurvivesFirstDeinit() throws {
        var second: SMCClient?
        do {
            guard let first = SMCClient() else { throw XCTSkip("SMC unavailable") }
            second = SMCClient()
            XCTAssertNotNil(first.read("FNum"))
            XCTAssertNotNil(second?.read("FNum"))
        }   // `first` deinitializes here and calls csmc_close() once.
        XCTAssertNotNil(second?.read("FNum"), "second client lost the shared connection")
    }
}
