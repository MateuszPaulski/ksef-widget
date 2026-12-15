import XCTest
@testable import KsefCore

final class AnnounceTests: XCTestCase {
    func testWritesAndReadsTheMarkPrivately() throws {
        let url = try temporaryDirectory().appendingPathComponent("announced.json")
        let mark = AnnounceMark(dataDir: "/tmp/x", indexLines: 3)

        try writeAnnounceMark(mark, to: url)

        XCTAssertEqual(try text(url), "{\"dataDir\":\"/tmp/x\",\"indexLines\":3}\n")
        XCTAssertEqual(try permissions(url), 0o600)
        XCTAssertEqual(readAnnounceMark(url), mark)
    }

    func testAMissingOrUnreadableMarkIsNil() throws {
        let dir = try temporaryDirectory()
        let url = dir.appendingPathComponent("announced.json")
        XCTAssertNil(readAnnounceMark(url))

        try Data("garbage".utf8).write(to: url)
        XCTAssertNil(readAnnounceMark(url))

        try Data("{\"dataDir\":\"/tmp/x\",\"indexLines\":-1}\n".utf8).write(to: url)
        XCTAssertNil(readAnnounceMark(url))

        try Data("{\"dataDir\":\"/tmp/x\",\"indexLines\":3,\"futureKey\":1}".utf8).write(to: url)
        XCTAssertEqual(readAnnounceMark(url), AnnounceMark(dataDir: "/tmp/x", indexLines: 3))
    }
}
