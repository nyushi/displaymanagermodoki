import Foundation

@main struct PolicyTests {
    @MainActor static func main() async {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ label: String) {
            guard condition() else { fatalError(label) }
            checks += 1
        }
        let coalescer = RefreshCoalescer(delayNanoseconds: 10_000_000)
        var calls = 0
        for _ in 0..<100 {
            coalescer.schedule { calls += 1 }
        }
        check(calls == 0, "No synchronous refresh")
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(calls == 1, "100 requests coalesce to one")
        coalescer.schedule { calls += 100 }
        coalescer.cancel()
        coalescer.schedule { calls += 1 }
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(calls == 2, "Cancelled work cannot clear or execute replacement")
        coalescer.schedule { calls += 100 }
        coalescer.cancel()
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(calls == 2, "Explicit refresh cancels pending refresh")
        check(DimmingPolicy.value(1) == nil, "No fully bright record")
        check(DimmingPolicy.value(0.3) == 0.3, "Retain active dim")
        let values: [UInt32: Float] = [1: 0.4, 2: 0.8, 3: 1, 4: 0.5]
        let retained = DimmingPolicy.retained(values, eligible: [1, 3, 4])
        check(retained == [1: 0.4, 4: 0.5], "Remove stale IDs and fully bright state")
        check(DimmingPolicy.retained(retained, eligible: []) == [:], "No dim state for absent displays")
        print("PASS: \(checks) display refresh and dimming policy checks")
    }
}
