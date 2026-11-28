import Foundation

/// Shared semantic relationship used by validation, editor feedback and runtime selection.
public enum GestureConflict {
    public static func overlaps(_ a: GestureOperation, _ b: GestureOperation) -> Bool {
        guard a.swipe == b.swipe,
              a.press == .any || b.press == .any || a.press == b.press,
              a.systemPress == .any || b.systemPress == .any || a.systemPress == b.systemPress else { return false }
        if !a.swipe { return a.long == b.long }
        return !Set(a.directions).intersection(b.directions).isEmpty
    }

    public static func subset(_ a: GestureOperation, of b: GestureOperation) -> Bool {
        guard a.swipe == b.swipe, b.press == .any || a.press == b.press,
              b.systemPress == .any || a.systemPress == b.systemPress else { return false }
        if !a.swipe { return a.long == b.long }
        return (!b.long || a.long) && Set(a.directions).isSubset(of: Set(b.directions))
    }

    public static func subset(_ a: GestureTrigger, of b: GestureTrigger) -> Bool {
        a.fingers == b.fingers && a.operations.count == b.operations.count
            && zip(a.operations, b.operations).allSatisfy { subset($0, of: $1) }
    }

    public static func ambiguousPair(_ bindings: [GestureBinding]) -> (GestureBinding, GestureBinding)? {
        let enabled = bindings.filter(\.enabled)
        for (index, a) in enabled.enumerated() {
            for b in enabled.dropFirst(index + 1) {
                guard a.trigger.fingers == b.trigger.fingers, a.trigger.region == b.trigger.region,
                      a.trigger.operations.count == b.trigger.operations.count,
                      zip(a.trigger.operations, b.trigger.operations).allSatisfy({ overlaps($0, $1) }) else { continue }
                let ab = subset(a.trigger, of: b.trigger), ba = subset(b.trigger, of: a.trigger)
                if ab == ba { return (a, b) }
            }
        }
        return nil
    }

    public static func hasContinuation(_ binding: GestureBinding, in bindings: [GestureBinding]) -> Bool {
        bindings.contains { other in
            other.enabled && other.trigger.fingers == binding.trigger.fingers
                && (other.trigger.region == binding.trigger.region || other.trigger.region == "any" || binding.trigger.region == "any")
                && other.trigger.operations.count > binding.trigger.operations.count
                && zip(binding.trigger.operations, other.trigger.operations).allSatisfy { overlaps($0, $1) }
        }
    }

    /// At most one maximal match is returned. Invalid, ambiguous input never falls back to file order.
    public static func best(_ bindings: [GestureBinding], region: String) -> GestureBinding? {
        let local = bindings.filter { $0.trigger.region == region }
        let candidates = local.isEmpty ? bindings.filter { $0.trigger.region == "any" } : local
        let maximal = candidates.filter { a in
            !candidates.contains { b in
                a.id != b.id && subset(b.trigger, of: a.trigger) && !subset(a.trigger, of: b.trigger)
            }
        }
        return maximal.count == 1 ? maximal[0] : nil
    }
}
