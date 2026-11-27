import Foundation
@testable import SheepitKit

extension SheepitClient {
    /// The in-memory queue depth without `$config_applied`: a served config queues one concurrently
    /// (outside the test's control), so an exact `status().queueDepth` is flaky wherever a config can land.
    func queuedDepthExcludingConfigApplied() -> Int {
        queuedEventNamesForTesting().filter { $0 != "$config_applied" }.count
    }
}
