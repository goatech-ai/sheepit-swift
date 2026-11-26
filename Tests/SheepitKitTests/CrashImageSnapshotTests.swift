import XCTest
import Darwin
import SheepitCrashHandler

/// The signal handler reads a pre-captured image list instead of calling dyld (C9): dyld's
/// accessors are not async-signal-safe. No signal is raised here; the snapshot is observed directly.
final class CrashImageSnapshotTests: IsolatedTestCase {
    private func path(ofImageContaining address: UnsafeRawPointer) -> String? {
        var info = Dl_info()
        guard dladdr(address, &info) != 0, let name = info.dli_fname else { return nil }
        return String(cString: name)
    }

    func testTheSnapshotHoldsTheLoadedImagesIncludingThisModule() throws {
        sheepit_image_snapshot_prepare()
        XCTAssertGreaterThan(sheepit_image_snapshot_count(), 0)
        let own: @convention(c) () -> UInt32 = sheepit_image_snapshot_count
        let ownPath = try XCTUnwrap(path(ofImageContaining: unsafeBitCast(own, to: UnsafeRawPointer.self)))
        XCTAssertTrue(sheepit_image_snapshot_contains_path(ownPath), ownPath)
    }

    func testPreparingTwiceDoesNotDuplicateImages() {
        sheepit_image_snapshot_prepare()
        let before = sheepit_image_snapshot_count()
        sheepit_image_snapshot_prepare()
        XCTAssertEqual(sheepit_image_snapshot_count(), before)
    }

    /// An image loaded after install reaches the snapshot through dyld's add-image callback.
    func testAnImageLoadedLaterIsAppended() throws {
        sheepit_image_snapshot_prepare()
        let handle = try XCTUnwrap(dlopen("/usr/lib/libexpat.1.dylib", RTLD_NOW))
        defer { dlclose(handle) }
        let symbol = try XCTUnwrap(dlsym(handle, "XML_ParserCreate"))
        let loaded = try XCTUnwrap(path(ofImageContaining: UnsafeRawPointer(symbol)))
        XCTAssertTrue(sheepit_image_snapshot_contains_path(loaded), loaded)
    }

    func testAPathThatWasNeverLoadedIsNotInTheSnapshot() {
        sheepit_image_snapshot_prepare()
        XCTAssertFalse(sheepit_image_snapshot_contains_path("/nonexistent/NotAnImage"))
    }
}
