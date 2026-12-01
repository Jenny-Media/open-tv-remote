import Testing
@testable import JoystickCore

@Suite("Discovery rescans")
struct DiscoveryScanTests {
    @Test func aNewScanForgetsMissingTVsAndIgnoresOlderCallbacks() {
        var scan = DiscoveryScan()
        let tv = DiscoveredTV(name: "Living Room", brand: .roku, host: "192.0.2.10")
        let first = scan.begin()
        scan.add(tv, from: first)
        scan.finish(first)
        #expect(scan.found == [tv])

        let second = scan.begin()
        scan.add(tv, from: first)
        scan.finish(first)
        #expect(scan.found.isEmpty)
        #expect(!scan.completed)
        scan.finish(second)
        #expect(scan.completed)
        #expect(scan.found.isEmpty)
    }

    @Test func completionWaitsForBonjourAndIgnoresAResolutionFromThePreviousScan() {
        var scan = DiscoveryScan()
        let first = scan.begin()
        let firstStarted = scan.startResolving("Bedroom", from: first)
        #expect(firstStarted)
        let second = scan.begin()
        let secondStarted = scan.startResolving("Bedroom", from: second)
        #expect(secondStarted)
        scan.finish(second)
        #expect(!scan.completed)
        scan.endResolving("Bedroom", from: first)
        #expect(!scan.completed)
        scan.endResolving("Bedroom", from: second)
        #expect(scan.completed)
    }

    @Test func canceledScanCannotCompleteAndTheNextCanRediscoverTheSameTV() {
        var scan = DiscoveryScan()
        let tv = DiscoveredTV(name: "Bedroom", brand: .lg, host: "192.0.2.20")
        let first = scan.begin()
        scan.stop()
        scan.add(tv, from: first)
        scan.finish(first)
        #expect(!scan.completed)
        #expect(scan.found.isEmpty)

        let second = scan.begin()
        scan.add(DiscoveredTV(name: "LG TV", brand: .lg, host: tv.host), from: second)
        scan.add(tv, from: second)
        scan.finish(second)
        #expect(scan.completed)
        #expect(scan.found == [tv])
    }
}
