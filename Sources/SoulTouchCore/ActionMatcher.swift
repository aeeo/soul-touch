import Foundation

/// 区域和两类力度的基础谓词；序列选择与歧义处理由 GestureConflict 负责。
public enum ActionMatcher {
    public static func candidates(
        _ bindings: [GestureBinding],
        fingers: Int,
        region: String,
        pressStage: Int,
        systemPressStage: Int = 0
    ) -> [GestureBinding] {
        bindings.filter { binding in
            binding.enabled
                && binding.trigger.fingers == fingers
                && regionMatches(binding.trigger.region, observed: region)
                && pressMatches(binding.trigger.press, stage: pressStage)
                && systemPressMatches(binding.trigger.systemPress, stage: systemPressStage)
        }
    }

    public static func regionMatches(_ expected: String, observed: String) -> Bool {
        expected == "any" || expected == observed
    }

    /// 接触力度两档：原始低档 0/1 均为轻触，2 为重触。
    public static func pressMatches(_ expected: PressLevel, stage: Int) -> Bool {
        switch expected {
        case .any:
            return true
        case .light:
            return (0...1).contains(stage)
        case .hard:
            return stage >= 2
        }
    }

    public static func systemPressMatches(_ expected: PressLevel, stage: Int) -> Bool {
        switch expected { case .any: return true; case .light: return stage == 1; case .hard: return stage == 2 }
    }

}
