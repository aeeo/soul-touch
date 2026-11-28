import XCTest
import SoulTouchCore
@testable import SoulTouchPlatform

final class SpatialHeatmapStoreTests: XCTestCase {
    func testCorruptFileIsPreservedUntilExplicitReset() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("heatmap.json")
        let corrupt = Data("broken".utf8)
        try corrupt.write(to: file)
        let store = SpatialHeatmapStore(fileURL: file)
        XCTAssertNotNil(store.lastError)
        store.record(TouchFrame(deviceID: 1, timestamp: 1, number: 1, contacts: [TouchContact(id: 1, state: 4, x: 0, y: 1)]))
        store.flush()
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        store.reset()
        XCTAssertNil(store.lastError)
        XCTAssertEqual(SpatialHeatmapStore(fileURL: file).snapshot().total, 0)
    }

    func testPersistencePrivacyModeAndReset() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("heatmap.json")
        let store = SpatialHeatmapStore(fileURL: file)
        store.record(TouchFrame(deviceID: 1, timestamp: 1, number: 1, contacts: [TouchContact(id: 1, state: 4, x: 0, y: 1)]))
        store.flush()
        XCTAssertEqual(SpatialHeatmapStore(fileURL: file).snapshot().bins[0], 1)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual((mode?.intValue ?? 0) & 0o777, 0o600)
        store.reset()
        XCTAssertEqual(store.snapshot().total, 0)
        XCTAssertEqual(SpatialHeatmapStore(fileURL: file).snapshot().total, 0)
    }
}
