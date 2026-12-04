import XCTest
@testable import TweakKitCore

final class TweakRegistryTests: XCTestCase {
    func testRegistryEmitsEventOnSet() {
        let registry = TweakRegistry.shared
        let key = "test.event.\(UUID().uuidString)"
        let tweak = Tweak<Int>(key, defaultValue: 1, registry: registry)
        let startHistoryCount = registry.history.count

        let expectation = XCTestExpectation(description: "Receives tweak event")
        let observerId = registry.addObserver { event in
            guard event.key == key else {
                return
            }
            XCTAssertEqual(event.oldValueString, "1")
            XCTAssertEqual(event.newValueString, "2")
            XCTAssertEqual(event.source, .code)
            expectation.fulfill()
        }
        defer { registry.removeObserver(observerId) }

        _ = tweak.set(2, source: .code)

        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(registry.lastTweak?.key, key)
        XCTAssertEqual(registry.history.count, startHistoryCount + 1)
    }

    func testRegistrySetFromStringRecordsEvent() {
        let registry = TweakRegistry.shared
        let key = "test.registry.\(UUID().uuidString)"
        _ = Tweak<Double>(key, defaultValue: 1.5, registry: registry)
        let startHistoryCount = registry.history.count

        let result = registry.set(key, valueString: "3.5", source: .web)
        switch result {
        case .success:
            break
        case .failure(let error):
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(registry.lastTweak?.key, key)
        XCTAssertEqual(registry.lastTweak?.newValueString, "3.5")
        XCTAssertEqual(registry.lastTweak?.source, .web)
        XCTAssertEqual(registry.history.count, startHistoryCount + 1)
    }

    func testConstraintsRejectOutOfRangeAndStepMismatchButAllowBoundaries() {
        let key = "test.constraints.\(UUID().uuidString)"
        let tweak = Tweak<Double>(
            key,
            defaultValue: 1,
            constraints: TweakConstraints(min: 0, max: 10, step: 1)
        )

        assertOutOfRange(tweak.set(-1), min: "0.0", max: "10.0")
        assertOutOfRange(
            TweakRegistry.shared.set(key, valueString: "11", source: .web),
            min: "0.0",
            max: "10.0"
        )
        XCTAssertEqual(tweak.currentValue, 1)

        switch tweak.set(4.5) {
        case .success:
            XCTFail("Expected a step mismatch")
        case .failure(let error):
            guard case .stepMismatch(step: "1.0")? = error as? TweakError else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        XCTAssertNoThrow(try tweak.set(0).get())
        XCTAssertEqual(tweak.currentValue, 0)
        XCTAssertNoThrow(try tweak.set(10).get())
        XCTAssertEqual(tweak.currentValue, 10)
    }

    func testObserversDefaultToMainThreadWhenChangedInBackground() {
        let registry = TweakRegistry.shared
        let key = "test.observer.main.\(UUID().uuidString)"
        let tweak = Tweak<Int>(key, defaultValue: 1, registry: registry)
        let expectation = XCTestExpectation(description: "Observer runs on the main thread")
        let observerId = registry.addObserver { event in
            guard event.key == key else {
                return
            }
            XCTAssertTrue(Thread.isMainThread)
            expectation.fulfill()
        }
        defer { registry.removeObserver(observerId) }

        DispatchQueue.global().async {
            _ = tweak.set(2)
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testTweakValueCanBeReadWhileWrittenFromAnotherThread() {
        let tweak = Tweak<String>("test.concurrent.\(UUID().uuidString)", defaultValue: "initial")
        let writes = DispatchGroup()
        writes.enter()

        DispatchQueue.global().async {
            defer { writes.leave() }
            for index in 0..<10_000 {
                _ = tweak.setFromString(index.isMultiple(of: 2) ? "first" : "second")
            }
        }

        while writes.wait(timeout: .now()) == .timedOut {
            _ = tweak.currentValue
        }
        XCTAssertTrue(["first", "second"].contains(tweak.currentValue))
    }

    private func assertOutOfRange(
        _ result: Result<Void, Error>,
        min expectedMin: String,
        max expectedMax: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        switch result {
        case .success:
            XCTFail("Expected an out-of-range error", file: file, line: line)
        case .failure(let error):
            guard case let .outOfRange(min, max)? = error as? TweakError else {
                return XCTFail("Unexpected error: \(error)", file: file, line: line)
            }
            XCTAssertEqual(min, expectedMin, file: file, line: line)
            XCTAssertEqual(max, expectedMax, file: file, line: line)
        }
    }
}
