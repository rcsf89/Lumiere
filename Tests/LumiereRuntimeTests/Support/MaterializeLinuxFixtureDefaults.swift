import Foundation
import Testing

/// Explicit only at synthetic named UserDefaults fixture writes. On Linux,
/// concurrent unrelated suites can read nil immediately after a named-domain
/// set; the source-reviewed R10/J probes reproduce it. Materialise the same
/// writer before the test reads the exact intended value, including through
/// a fresh handle. Never invoke this from production, standard preferences,
/// physical Windows tests or storage-failure/transaction tests.
func materializeLinuxFixtureDefaults(_ writer: UserDefaults) {
    #if os(Linux)
    #expect(writer.synchronize() == true, "The synthetic Linux preference domain did not materialise")
    #endif
}
