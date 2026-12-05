import XCTest
import SwiftUI
@testable import CabalmailUI

/// `Image(platformImageData:)`, the decode behind a sender's Contacts photo
/// in `AvatarView`: bytes the platform's image class reads give an image,
/// and anything else gives nil, so the avatar falls back to its initials.
@MainActor
final class PlatformImageTests: XCTestCase {
    /// A 1 by 1 RGBA PNG.
    private static let png = Data(base64Encoded: """
        iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==
        """)

    func testImageBytesDecode() throws {
        let data = try XCTUnwrap(Self.png, "the fixture is not valid base64")
        XCTAssertNotNil(Image(platformImageData: data))
    }

    func testBytesThatAreNotAnImageGiveNil() {
        XCTAssertNil(Image(platformImageData: Data("not an image".utf8)))
        XCTAssertNil(Image(platformImageData: Data()))
    }
}
