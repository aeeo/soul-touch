/**
 * 系统触控板手势冲突检测（配置 v4）。
 *
 * 这是 Swift `SystemConflicts.swift` 的 JS 镜像：映射表、取值解释、评估器与
 * 报告字段名逐项对齐，同一份 `lib/fixtures/system-conflicts/*.json` 在两边必须
 * 得出相同结论。区别只在读取方式：
 *
 * - Swift 用 CFPreferences 结构化取值；
 * - 这里用 `defaults export <domain> -` 取 XML plist（只读，timeout 2000ms，
 *   maxBuffer 1MB），按 `<true/>` / `<false/>` / `<integer>` / `<string>` 的显式
 *   类型解析，并且只保留白名单键，不落整份偏好域。
 *
 * 只读边界：绝不写 defaults、绝不申请权限、绝不改系统设置。
 * `readPreferenceSnapshot()` 才碰系统；`evaluateSystemConflicts()` 是纯函数，
 * 测试可以直接注入夹具快照。
 */
import { execFileSync } from 'node:child_process';

/** 与 Swift `SystemPreferenceDomain` 同形。 */
const BUILT_IN_TRACKPAD_DOMAIN = 'com.apple.AppleMultitouchTrackpad';
const BLUETOOTH_TRACKPAD_DOMAIN = 'com.apple.driver.AppleBluetoothMultitouch.trackpad';
const DOCK_DOMAIN = 'com.apple.dock';

/** 与 Swift `SystemPreferenceDomain` 同形。 */
export const SYSTEM_PREFERENCE_DOMAINS = {
  builtInTrackpad: BUILT_IN_TRACKPAD_DOMAIN,
  bluetoothTrackpad: BLUETOOTH_TRACKPAD_DOMAIN,
  dock: DOCK_DOMAIN,
  trackpadDomains: [BUILT_IN_TRACKPAD_DOMAIN, BLUETOOTH_TRACKPAD_DOMAIN],
  all: [BUILT_IN_TRACKPAD_DOMAIN, BLUETOOTH_TRACKPAD_DOMAIN, DOCK_DOMAIN],
};

/** 与 Swift `SystemConflictPolicy` 同形。 */
export const CONFLICT_POLICIES = ['systemFirst', 'warnOnly'];

const TRACKPAD_DOMAINS = SYSTEM_PREFERENCE_DOMAINS.trackpadDomains;

const PREFERENCE_READ_TIMEOUT_MS = 2000;
const PREFERENCE_READ_MAX_BUFFER = 1024 * 1024;
const DOMAIN_READ_ERROR = '无法读取偏好域（可能不存在或没有读取权限）';
const DOMAIN_PARSE_ERROR = '偏好域导出结果不是可以解析的 XML plist';

const DEVICE_SCOPE = 'unknown';
const DEVICE_SCOPE_NOTE =
  '设备来源未确认：没有用新的私有 API 区分内置与蓝牙触控板，按两个偏好域的保守并集判断潜在竞争';

/** 与 Swift `SystemConflictVerdict` 同形。 */
export const CONFLICT_VERDICTS = {
  conflict: 3,
  potential: 2,
  unknown: 1,
  noKnownConflict: 0,
};

/** dock 域的四个手势总开关在键缺失时按系统默认开启解释（未逐项验证）。 */
const MISSING_DOCK_DEFAULT = {
  state: 'on',
  mode: '默认开启',
  note: 'com.apple.dock 未写入该键；按系统默认开启解释，尚未在本机逐步验证',
  verified: false,
};

/**
 * 与 Swift `SystemGestureSettings.rules` 同序同形。
 *
 * interpretation：
 * - booleanFlag：true = on；
 * - invertedBooleanFlag：false = on（ForceSuppressed）；
 * - numberMode：0 = off，列出的值 = on 并带模式名，其他数字 = unknown；
 * - numberSwitch：0 = off，任何非零 = on，已知模式带名字。
 */
export const SYSTEM_GESTURE_RULES = [
  {
    id: 'threeFingerDrag',
    name: '三指拖移',
    key: 'TrackpadThreeFingerDrag',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: { type: 'numberSwitch', modes: { 1: '开启' } },
    verified: false,
    evidence: '辅助功能 → 指针控制 → 触控板选项；0 关闭，1 开启（取值语义待本机逐步验证）',
  },
  {
    id: 'threeFingerTap',
    name: '查询与数据检测（三指轻点）',
    key: 'TrackpadThreeFingerTapGesture',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: { type: 'numberMode', modes: { 2: '用三指轻点' } },
    verified: false,
    evidence: '触控板 → 光标与点按；0 关闭，2 用三指轻点，其他值未验证',
  },
  {
    id: 'threeFingerHorizontalSwipe',
    name: '三指左右轻扫',
    key: 'TrackpadThreeFingerHorizSwipeGesture',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: {
      type: 'numberSwitch',
      modes: { 1: '在页面间轻扫', 2: '在全屏应用之间轻扫' },
    },
    verified: false,
    evidence: '触控板 → 更多手势；0 关闭，1/2 为两种轻扫模式',
  },
  {
    id: 'threeFingerVerticalSwipe',
    name: '三指上下轻扫',
    key: 'TrackpadThreeFingerVertSwipeGesture',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: {
      type: 'numberSwitch',
      modes: { 1: '调度中心或 App Exposé', 2: '调度中心或 App Exposé' },
    },
    verified: false,
    evidence: '触控板 → 更多手势；0 关闭，非零表示三指上下轻扫参与系统手势',
  },
  {
    id: 'fourFingerHorizontalSwipe',
    name: '四指左右轻扫',
    key: 'TrackpadFourFingerHorizSwipeGesture',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: {
      type: 'numberSwitch',
      modes: { 1: '在页面间轻扫', 2: '在全屏应用之间轻扫' },
    },
    verified: false,
    evidence: '触控板 → 更多手势；0 关闭，1/2 为两种轻扫模式',
  },
  {
    id: 'fourFingerVerticalSwipe',
    name: '四指上下轻扫',
    key: 'TrackpadFourFingerVertSwipeGesture',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: {
      type: 'numberSwitch',
      modes: { 1: '调度中心或 App Exposé', 2: '调度中心或 App Exposé' },
    },
    verified: false,
    evidence: '触控板 → 更多手势；0 关闭，非零表示四指上下轻扫参与系统手势',
  },
  {
    id: 'twoFingerSmartZoom',
    name: '智能缩放（双指轻点两下）',
    key: 'TrackpadTwoFingerDoubleTapGesture',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: { type: 'numberSwitch', modes: { 1: '开启' } },
    verified: false,
    evidence: '触控板 → 滚动与缩放；0 关闭，1 开启',
  },
  {
    id: 'twoFingerRightEdgeSwipe',
    name: '通知中心（双指从右边缘轻扫）',
    key: 'TrackpadTwoFingerFromRightEdgeSwipeGesture',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: { type: 'numberSwitch', modes: { 2: '通知中心' } },
    verified: false,
    evidence: '触控板 → 更多手势；0 关闭，非零为通知中心模式',
  },
  {
    id: 'secondaryClick',
    name: '辅助点按',
    key: 'TrackpadRightClick',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: {
      type: 'numberSwitch',
      modes: { 1: '用双指轻点', 2: '用双指点按' },
    },
    verified: false,
    evidence: '触控板 → 光标与点按；0 关闭，1/2 为两种辅助点按方式',
  },
  {
    id: 'cornerClick',
    name: '角落辅助点按',
    key: 'TrackpadCornerSecondaryClick',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: { type: 'numberMode', modes: { 1: '左下角', 2: '右下角' } },
    verified: false,
    evidence: '触控板 → 光标与点按；0 关闭，1 左下角，2 右下角',
  },
  {
    id: 'forceClick',
    name: '用力点按与触感反馈',
    key: 'ForceSuppressed',
    domains: TRACKPAD_DOMAINS,
    missingDefault: null,
    interpretation: { type: 'invertedBooleanFlag' },
    verified: false,
    evidence: 'ForceSuppressed 为 false 时用力点按开启；键名方向与直觉相反',
  },
  {
    id: 'dockMissionControl',
    name: '调度中心手势',
    key: 'showMissionControlGestureEnabled',
    domains: [DOCK_DOMAIN],
    missingDefault: MISSING_DOCK_DEFAULT,
    interpretation: { type: 'booleanFlag' },
    verified: false,
    evidence: '系统设置 → 触控板 → 更多手势 → 调度中心',
  },
  {
    id: 'dockAppExpose',
    name: 'App Exposé 手势',
    key: 'showAppExposeGestureEnabled',
    domains: [DOCK_DOMAIN],
    missingDefault: MISSING_DOCK_DEFAULT,
    interpretation: { type: 'booleanFlag' },
    verified: false,
    evidence: '系统设置 → 触控板 → 更多手势 → App Exposé',
  },
  {
    id: 'dockShowDesktop',
    name: '显示桌面手势',
    key: 'showDesktopGestureEnabled',
    domains: [DOCK_DOMAIN],
    missingDefault: MISSING_DOCK_DEFAULT,
    interpretation: { type: 'booleanFlag' },
    verified: false,
    evidence: '系统设置 → 触控板 → 更多手势 → 显示桌面',
  },
  {
    id: 'dockLaunchpad',
    name: '启动台手势',
    key: 'showLaunchpadGestureEnabled',
    domains: [DOCK_DOMAIN],
    missingDefault: MISSING_DOCK_DEFAULT,
    interpretation: { type: 'booleanFlag' },
    verified: false,
    evidence: '系统设置 → 触控板 → 更多手势 → 启动台',
  },
];

/** 只保留白名单键：域 → 键列表，与 Swift `whitelistedKeys` 一致。 */
export function whitelistedKeys() {
  const out = {};
  for (const rule of SYSTEM_GESTURE_RULES) {
    for (const domain of rule.domains) {
      (out[domain] ||= []).push(rule.key);
    }
  }
  return out;
}

/* ------------------------------------------------------------------ */
/* 原始值与解释（与 Swift PreferenceRaw / interpret 同形）              */
/* ------------------------------------------------------------------ */

/** 便于日志与诊断的原始值文本，与 Swift `PreferenceRaw.display` 一致。 */
function displayRaw(raw) {
  if (!raw || typeof raw !== 'object') return 'null';
  switch (raw.kind) {
    case 'boolean':
      return raw.bool === true ? 'true' : 'false';
    case 'integer':
      return String(typeof raw.int === 'number' ? raw.int : 0);
    case 'text':
      return `"${typeof raw.text === 'string' ? raw.text : ''}"`;
    default:
      return 'null';
  }
}

/** 只按值本身解释成数字，不做键语义推断。 */
function numericValue(raw) {
  if (!raw || typeof raw !== 'object') return null;
  if (raw.kind === 'boolean') return raw.bool === true ? 1 : 0;
  if (raw.kind === 'integer') {
    return Number.isInteger(raw.int) ? raw.int : null;
  }
  return null;
}

/** 单个原始值 → {state, mode, note}，与 Swift `SystemGestureSettings.interpret` 一致。 */
function interpretRaw(raw, rule) {
  if (!raw) {
    // 只有验证过的默认规则才能解释缺失；否则保持 unknown。
    if (rule.missingDefault && rule.missingDefault.verified) {
      return {
        state: rule.missingDefault.state,
        mode: rule.missingDefault.mode,
        note: rule.missingDefault.note,
      };
    }
    if (rule.missingDefault) {
      return {
        state: 'unknown',
        mode: null,
        note: `${rule.missingDefault.note}；默认规则未验证，按 unknown 处理`,
      };
    }
    return { state: 'unknown', mode: null, note: '键缺失，且没有经过验证的默认值规则' };
  }

  const interpretation = rule.interpretation || { type: 'booleanFlag' };
  switch (interpretation.type) {
    case 'booleanFlag':
      if (raw.kind === 'boolean') {
        if (typeof raw.bool !== 'boolean') {
          return { state: 'unknown', mode: null, note: '布尔值缺失' };
        }
        return { state: raw.bool ? 'on' : 'off', mode: raw.bool ? '开启' : null, note: null };
      }
      if (raw.kind === 'integer') {
        if (!Number.isInteger(raw.int)) {
          return { state: 'unknown', mode: null, note: '整数值缺失' };
        }
        if (raw.int === 0) return { state: 'off', mode: null, note: null };
        if (raw.int === 1) return { state: 'on', mode: '开启', note: null };
        return {
          state: 'unknown',
          mode: null,
          note: `值 ${raw.int} 不是布尔或 0/1`,
        };
      }
      if (raw.kind === 'text') {
        return { state: 'unknown', mode: null, note: '值是字符串，无法按布尔开关解释' };
      }
      return { state: 'unknown', mode: null, note: '值类型不受支持' };

    case 'invertedBooleanFlag':
      if (raw.kind === 'boolean') {
        if (typeof raw.bool !== 'boolean') {
          return { state: 'unknown', mode: null, note: '布尔值缺失' };
        }
        return { state: raw.bool ? 'off' : 'on', mode: raw.bool ? null : '开启', note: null };
      }
      if (raw.kind === 'integer') {
        if (!Number.isInteger(raw.int)) {
          return { state: 'unknown', mode: null, note: '整数值缺失' };
        }
        if (raw.int === 1) return { state: 'off', mode: null, note: null };
        if (raw.int === 0) return { state: 'on', mode: '开启', note: null };
        return {
          state: 'unknown',
          mode: null,
          note: `值 ${raw.int} 不是反相布尔或 0/1`,
        };
      }
      if (raw.kind === 'text') {
        return { state: 'unknown', mode: null, note: '值是字符串，无法按反相布尔解释' };
      }
      return { state: 'unknown', mode: null, note: '值类型不受支持' };

    case 'numberMode':
    case 'numberSwitch': {
      const value = numericValue(raw);
      if (value === null) {
        return {
          state: 'unknown',
          mode: null,
          note: `值类型不受支持：${displayRaw(raw)}`,
        };
      }
      if (value === 0) return { state: 'off', mode: null, note: null };
      const mode = interpretation.modes ? interpretation.modes[value] : undefined;
      if (interpretation.type === 'numberMode') {
        if (mode !== undefined) return { state: 'on', mode, note: null };
        return {
          state: 'unknown',
          mode: null,
          note: `值 ${value} 的含义未在当前系统验证`,
        };
      }
      return { state: 'on', mode: mode !== undefined ? mode : `开启（值 ${value}）`, note: null };
    }

    default:
      return { state: 'unknown', mode: null, note: '未知的取值解释方式' };
  }
}

/** 单条设置项：两个偏好域按保守并集合并。 */
function deriveSetting(rule, snapshot) {
  const rawValues = {};
  const notes = [];
  const contributions = [];
  const domains = snapshot && snapshot.domains && typeof snapshot.domains === 'object'
    ? snapshot.domains
    : {};

  for (const domain of rule.domains) {
    const domainSnapshot = domains[domain];
    if (domainSnapshot && typeof domainSnapshot.error === 'string' && domainSnapshot.error) {
      notes.push(`${domain} 读取失败：${domainSnapshot.error}`);
      contributions.push({
        domain,
        state: 'unknown',
        mode: null,
        note: domainSnapshot.error,
      });
      continue;
    }
    const raw = domainSnapshot && domainSnapshot.values
      ? domainSnapshot.values[rule.key]
      : undefined;
    if (!raw) {
      if (!domainSnapshot) {
        notes.push(`${domain} 没有读取结果`);
        contributions.push({ domain, state: 'unknown', mode: null, note: '没有读取结果' });
      }
      continue;
    }
    rawValues[domain] = raw;
    const interpreted = interpretRaw(raw, rule);
    contributions.push({
      domain,
      state: interpreted.state,
      mode: interpreted.mode,
      note: interpreted.note,
    });
    if (interpreted.note) notes.push(`${domain}：${interpreted.note}`);
  }

  if (contributions.length === 0) {
    if (rule.missingDefault && rule.missingDefault.verified) {
      notes.push(rule.missingDefault.note);
      return {
        id: rule.id,
        name: rule.name,
        key: rule.key,
        domains: rule.domains,
        evidence: rule.evidence,
        state: rule.missingDefault.state,
        mode: rule.missingDefault.mode,
        verified: rule.missingDefault.verified,
        rawValues,
        notes,
      };
    }
    notes.push(
      Object.keys(domains).length === 0
        ? '尚未读取系统偏好'
        : '所有适用偏好域都没有该键，且没有验证过的默认值规则',
    );
    return {
      id: rule.id,
      name: rule.name,
      key: rule.key,
      domains: rule.domains,
      evidence: rule.evidence,
      state: 'unknown',
      mode: null,
      verified: false,
      rawValues,
      notes,
    };
  }

  if (contributions.some((item) => item.state === 'on')) {
    const on = contributions.filter((item) => item.state === 'on');
    if (on.length > 1 && new Set(on.map((item) => item.mode ?? '')).size > 1) {
      notes.push('两个偏好域取值不同，按保守并集取开启');
    }
    const firstWithMode = on.find(
      (item) => item.mode !== null && item.mode !== undefined,
    );
    return {
      id: rule.id,
      name: rule.name,
      key: rule.key,
      domains: rule.domains,
      evidence: rule.evidence,
      state: 'on',
      mode: firstWithMode ? firstWithMode.mode : null,
      verified: rule.verified,
      rawValues,
      notes,
    };
  }
  if (contributions.some((item) => item.state === 'unknown')) {
    return {
      id: rule.id,
      name: rule.name,
      key: rule.key,
      domains: rule.domains,
      evidence: rule.evidence,
      state: 'unknown',
      mode: null,
      verified: false,
      rawValues,
      notes,
    };
  }
  return {
    id: rule.id,
    name: rule.name,
    key: rule.key,
    domains: rule.domains,
    evidence: rule.evidence,
    state: 'off',
    mode: null,
    verified: rule.verified,
    rawValues,
    notes,
  };
}

/** 映射全部设置项，与 Swift `SystemGestureSettings.derive` 一致。 */
export function deriveSystemSettings(snapshot) {
  return SYSTEM_GESTURE_RULES.map((rule) => deriveSetting(rule, snapshot));
}

/* ------------------------------------------------------------------ */
/* 绑定评估（与 Swift SystemConflictEvaluator 同形）                   */
/* ------------------------------------------------------------------ */

function severityOf(verdict) {
  return verdict in CONFLICT_VERDICTS ? CONFLICT_VERDICTS[verdict] : 0;
}

function worse(a, b) {
  return severityOf(a) >= severityOf(b) ? a : b;
}

const hasHorizontal = (directions) =>
  directions.some((direction) => direction !== 'up' && direction !== 'down');

const hasVertical = (directions) =>
  directions.some((direction) => direction !== 'left' && direction !== 'right');

/** 绑定依赖的系统设置项与前置开关，与 Swift `relevance(for:)` 逐条一致。 */
function relevanceForTrigger(trigger) {
  const refs = [];
  const add = (settingId, gates, reason) => {
    const gatesList = gates || [];
    const exists = refs.some(
      (ref) =>
        ref.settingId === settingId
        && ref.reason === reason
        && ref.gates.length === gatesList.length
        && ref.gates.every((gate, index) => gate === gatesList[index]),
    );
    if (!exists) refs.push({ settingId, gates: gatesList, reason });
  };

  if (!trigger || typeof trigger !== 'object') return refs;
  const fingers = trigger.fingers;
  const operations = Array.isArray(trigger.operations) ? trigger.operations : [];
  if (operations.length === 0) return refs;

  for (const operation of operations) {
    if (!operation || typeof operation !== 'object') continue;
    const directions = Array.isArray(operation.directions) ? operation.directions : [];

    if (operation.systemPress !== 'any') {
      add('forceClick', [], '本操作要求系统按压阶段，可能与用力点按同时识别');
    }

    switch (fingers) {
      case 3:
        add(
          'threeFingerDrag',
          [],
          '系统三指拖移会接管三指接触，本绑定只在系统未开启拖移时才不重叠',
        );
        if (operation.swipe) {
          if (hasHorizontal(directions)) {
            add(
              'threeFingerHorizontalSwipe',
              [],
              '三指横向滑动会与系统三指左右轻扫同时识别',
            );
          }
          if (hasVertical(directions)) {
            if (directions.includes('up')) {
              add(
                'threeFingerVerticalSwipe',
                ['dockMissionControl'],
                '三指上滑会与系统调度中心手势同时识别',
              );
            }
            if (directions.includes('down')) {
              add(
                'threeFingerVerticalSwipe',
                ['dockAppExpose'],
                '三指下滑会与系统 App Exposé 手势同时识别',
              );
            }
            if (directions.some((d) => ['upLeft', 'upRight', 'downLeft', 'downRight'].includes(d))) {
              add('threeFingerVerticalSwipe', [], '斜向滑动包含纵向分量');
            }
          }
        } else {
          add('threeFingerTap', [], '三指轻点/长按会与系统查询与数据检测同时识别');
        }
        break;

      case 4:
        if (operation.swipe) {
          if (hasHorizontal(directions)) {
            add(
              'fourFingerHorizontalSwipe',
              [],
              '四指横向滑动会与系统四指左右轻扫（切换桌面或全屏应用）同时识别',
            );
          }
          if (['up', 'upLeft', 'upRight'].some((d) => directions.includes(d))) {
            add(
              'fourFingerVerticalSwipe',
              ['dockMissionControl'],
              '四指上滑会与系统调度中心手势同时识别',
            );
          }
          if (['down', 'downLeft', 'downRight'].some((d) => directions.includes(d))) {
            add(
              'fourFingerVerticalSwipe',
              ['dockAppExpose'],
              '四指下滑会与系统 App Exposé 手势同时识别',
            );
          }
        }
        break;

      case 2:
        if (operation.swipe) {
          if (['right', 'upRight', 'downRight'].some((d) => directions.includes(d))) {
            add(
              'twoFingerRightEdgeSwipe',
              [],
              '双指向右滑动会与系统通知中心轻扫同时识别',
            );
          }
        } else {
          add('twoFingerSmartZoom', [], '双指轻点两下会与系统智能缩放同时识别');
          add('secondaryClick', [], '双指轻点/长按会与系统辅助点按同时识别');
        }
        break;

      case 1:
        if (!operation.swipe) {
          add(
            'cornerClick',
            [],
            '单指在角落点按会与系统角落辅助点按同时识别（区域不是无冲突证据）',
          );
        }
        break;

      default:
        break;
    }
  }

  return refs;
}

/** 覆盖范围之外的手势族必须显式说明，不能默认当成安全。 */
function unmappedFamilies(trigger) {
  const notes = [];
  if (!trigger || typeof trigger !== 'object') return notes;
  const fingers = trigger.fingers;
  const operations = Array.isArray(trigger.operations) ? trigger.operations : [];
  if (fingers >= 5) {
    notes.push('五指组合未覆盖：没有验证过的五指系统手势映射，结论只代表当前规则');
  }
  if (fingers === 4 && operations.some((operation) => operation && !operation.swipe)) {
    notes.push('四指轻点/长按未覆盖：系统是否有同类动作尚未验证');
  }
  return notes;
}

function baseCoverage(bindings) {
  const notes = [
    '已覆盖：三指（拖移、查询轻点、左右/上下轻扫）、四指轻扫、二指（智能缩放、通知中心、辅助点按）、单指角落点按、系统按压（用力点按）',
    '未覆盖：捏合与旋转动作（配置 v4 不提供）、三指以上非滑动组合、系统键盘/鼠标触发的同类动作',
    '`unknown` 只说明读取或映射不确定，不等于关闭；`noKnownConflict` 只说明当前规则没发现冲突',
    '设备热插拔没有可靠的系统通知；依赖 App 回到前台、系统唤醒与手动「重新检测」',
  ];
  if (bindings.some((binding) => binding && binding.trigger && binding.trigger.fingers >= 5)) {
    notes.push('本次配置包含五指绑定，五指系统手势没有验证过的映射');
  }
  return notes;
}

/** 单条绑定的评估，与 Swift `assess(_:policy:lookup:)` 一致。 */
function assessBinding(binding, policy, lookup, fresh) {
  const coverageNotes = binding ? unmappedFamilies(binding.trigger) : [];
  if (!binding || binding.enabled !== true) {
    return {
      bindingId: binding && binding.id ? binding.id : '',
      configuredEnabled: false,
      effectiveEnabled: false,
      verdict: 'noKnownConflict',
      settingIds: [],
      reasons: ['已停用，不参与执行'],
      coverageNotes,
      blocked: false,
    };
  }

  const refs = relevanceForTrigger(binding.trigger);
  const settingIds = [];
  const reasons = [];
  let worst = 'noKnownConflict';

  for (const ref of refs) {
    const item = lookup.get(ref.settingId);
    if (!item) continue;
    if (!settingIds.includes(item.id)) settingIds.push(item.id);

    let gateUnknown = null;
    let gateOff = null;
    for (const gate of ref.gates) {
      const gateItem = lookup.get(gate);
      if (!gateItem) continue;
      if (!settingIds.includes(gateItem.id)) settingIds.push(gateItem.id);
      if (gateItem.state === 'off') gateOff = gateItem.name;
      else if (gateItem.state === 'unknown') gateUnknown = gateItem.name;
    }

    if (gateOff) {
      reasons.push(`系统「${gateOff}」已关闭，${ref.reason}`);
      continue;
    }
    if (gateUnknown) {
      worst = worse(worst, 'unknown');
      reasons.push(`无法确定系统「${gateUnknown}」的状态；${ref.reason}`);
      continue;
    }

    if (item.state === 'off') continue;
    if (item.state === 'unknown') {
      worst = worse(worst, 'unknown');
      const detail = item.notes.length > 0 ? `（${item.notes[0]}）` : '';
      reasons.push(`无法确定系统「${item.name}」的状态${detail}；${ref.reason}`);
      continue;
    }

    // item.state === 'on'
    const verdict = item.verified ? 'conflict' : 'potential';
    worst = worse(worst, verdict);
    const mode = item.mode ? `，模式：${item.mode}` : '';
    if (item.verified) {
      reasons.push(`系统「${item.name}」已开启${mode}；${ref.reason}`);
    } else {
      reasons.push(
        `系统「${item.name}」显示开启${mode}，但取值含义尚未在当前系统验证；${ref.reason}`,
      );
    }
  }

  // 相关设置项一条都没读到：按 unknown 处理，不当作安全。
  if (refs.length > 0 && settingIds.length === 0) {
    worst = worse(worst, 'unknown');
    reasons.push('相关系统设置项没有读取结果');
  }
  // 快照过期（读取失败或超时）：旧值不能当作 fresh 放行任何绑定。
  if (fresh !== true) {
    worst = worse(worst, 'unknown');
    reasons.push(
      '系统手势快照已过期（读取失败或超时），结论按 unknown 处理；显示的是上一次成功读取的值',
    );
  }

  const blocked = policy === 'systemFirst' && severityOf(worst) > 0;
  if (blocked) {
    reasons.push(
      '按 systemConflictPolicy=systemFirst 暂缓本绑定；可在设置里选择 warnOnly 继续尝试',
    );
  }
  if (reasons.length === 0) {
    reasons.push('当前覆盖规则没有发现已知冲突，不代表系统保证安全');
  }

  return {
    bindingId: binding.id,
    configuredEnabled: true,
    effectiveEnabled: !blocked,
    verdict: worst,
    settingIds,
    reasons,
    coverageNotes,
    blocked,
  };
}

/**
 * 纯函数：对一份快照与一组绑定做系统手势冲突评估。
 * 返回对象键名与 Swift `SystemConflictReport` 完全相同。
 *
 * @param {Array<{id:string,enabled:boolean,trigger:object}>} bindings
 * @param {object} snapshot 与 Swift `SystemPreferenceSnapshot` JSON 同形
 * @param {'systemFirst'|'warnOnly'} [policy]
 */
export function evaluateSystemConflicts(bindings, snapshot, policy = 'systemFirst') {
  const effectivePolicy = policy === undefined || policy === null ? 'systemFirst' : policy;
  if (!CONFLICT_POLICIES.includes(effectivePolicy)) {
    throw new Error(`未知的系统手势冲突策略：${String(policy)}`);
  }

  const source = snapshot && typeof snapshot === 'object' ? snapshot : {};
  const list = Array.isArray(bindings) ? bindings : [];
  const settings = deriveSystemSettings(source);
  const lookup = new Map(settings.map((item) => [item.id, item]));

  const assessments = [];
  const blockedBindingIds = [];
  let riskCoverage = baseCoverage(list);
  const fresh = source.fresh === true;

  for (const binding of list) {
    const assessment = assessBinding(binding, effectivePolicy, lookup, fresh);
    assessments.push(assessment);
    if (assessment.blocked) blockedBindingIds.push(binding.id);
    if (binding && binding.enabled === true) {
      for (const note of unmappedFamilies(binding.trigger)) {
        if (!riskCoverage.includes(note)) riskCoverage.push(note);
      }
    }
  }

  const domains = source.domains && typeof source.domains === 'object' ? source.domains : {};
  const domainErrors = {};
  for (const [name, domain] of Object.entries(domains)) {
    if (domain && typeof domain.error === 'string' && domain.error) {
      domainErrors[name] = domain.error;
    }
  }

  return {
    policy: effectivePolicy,
    snapshotGeneration: Number.isInteger(source.generation) ? source.generation : 1,
    capturedAt: typeof source.capturedAt === 'string' ? source.capturedAt : new Date().toISOString(),
    evaluatedAt: new Date().toISOString(),
    fresh,
    deviceScope: DEVICE_SCOPE,
    deviceScopeNote: DEVICE_SCOPE_NOTE,
    settings,
    assessments,
    blockedBindingIds,
    riskCoverage,
    domainErrors,
    snapshotNotes: Array.isArray(source.notes) ? [...source.notes] : [],
  };
}

/* ------------------------------------------------------------------ */
/* 系统偏好读取（只读）                                                 */
/* ------------------------------------------------------------------ */

const decodeXmlText = (text) =>
  String(text)
    .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_, decimal) => String.fromCodePoint(Number(decimal)))
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&amp;/g, '&');

/** 递归解析 XML plist 节点；只认显式类型，不猜类型。 */
function parsePlistNode(text, start) {
  let cursor = start;
  while (cursor < text.length && /\s/.test(text[cursor])) cursor += 1;
  if (text[cursor] !== '<') throw new Error('plist 节点格式不对');
  const tagEnd = text.indexOf('>', cursor);
  if (tagEnd < 0) throw new Error('plist 标签未闭合');

  const tag = text.slice(cursor + 1, tagEnd).trim();
  const selfClosing = tag.endsWith('/');
  const name = tag.replace(/\/$/, '').trim().split(/\s+/)[0].toLowerCase();
  cursor = tagEnd + 1;

  if (name === 'dict' || name === 'array') {
    if (selfClosing) {
      return { node: { type: name, value: name === 'dict' ? {} : [] }, next: cursor };
    }
    const value = name === 'dict' ? {} : [];
    for (;;) {
      while (cursor < text.length && /\s/.test(text[cursor])) cursor += 1;
      if (text.startsWith('</', cursor)) {
        const closeEnd = text.indexOf('>', cursor);
        if (closeEnd < 0) throw new Error('plist 容器未闭合');
        cursor = closeEnd + 1;
        break;
      }
      if (name === 'dict') {
        while (cursor < text.length && /\s/.test(text[cursor])) cursor += 1;
        if (!text.startsWith('<key>', cursor)) throw new Error('plist 缺少 key');
        const keyEnd = text.indexOf('</key>', cursor);
        if (keyEnd < 0) throw new Error('plist key 未闭合');
        const key = decodeXmlText(text.slice(cursor + 5, keyEnd));
        const child = parsePlistNode(text, keyEnd + 6);
        value[key] = child.node;
        cursor = child.next;
      } else {
        const child = parsePlistNode(text, cursor);
        value.push(child.node);
        cursor = child.next;
      }
    }
    return { node: { type: name, value }, next: cursor };
  }

  if (name === 'true' || name === 'false') {
    return { node: { type: name, text: null }, next: cursor };
  }
  if (selfClosing) {
    return { node: { type: name, text: null }, next: cursor };
  }

  const closeTag = `</${name}>`;
  const closeIndex = text.indexOf(closeTag, cursor);
  if (closeIndex < 0) throw new Error('plist 值未闭合');
  return {
    node: { type: name, text: decodeXmlText(text.slice(cursor, closeIndex)) },
    next: closeIndex + closeTag.length,
  };
}

function parsePlistXml(xml) {
  const match = /<plist\b[^>]*>([\s\S]*)<\/plist>/.exec(String(xml || ''));
  if (!match) throw new Error('不是 plist');
  return parsePlistNode(match[1], 0).node;
}

/** plist 节点 → PreferenceRaw；不认识的类型返回 null（按 unknown 处理）。 */
function rawFromPlistNode(node) {
  if (!node) return null;
  switch (node.type) {
    case 'true':
      return { kind: 'boolean', bool: true };
    case 'false':
      return { kind: 'boolean', bool: false };
    case 'integer': {
      const value = Number(node.text);
      return Number.isInteger(value)
        ? { kind: 'integer', int: value }
        : { kind: 'text', text: String(node.text ?? '') };
    }
    case 'real': {
      const value = Number(node.text);
      if (Number.isFinite(value) && Number.isInteger(value) && Math.abs(value) < 1e9) {
        return { kind: 'integer', int: value };
      }
      return { kind: 'text', text: String(node.text ?? '') };
    }
    case 'string':
      return { kind: 'text', text: String(node.text ?? '') };
    default:
      return null;
  }
}

/**
 * 读一次系统偏好快照：`defaults export <domain> -` → XML plist → 白名单键。
 *
 * 与 Swift 一致：只读白名单键；域读不到时保留 `{domain, values:{}, error}`。
 * JS 侧没有快照存储，代次恒为 0（App 写入 runtime.json 的那份才带真实代次）。
 */
export function readPreferenceSnapshot() {
  const started = Date.now();
  const whitelist = whitelistedKeys();
  const domains = {};
  const notes = [];

  for (const domain of SYSTEM_PREFERENCE_DOMAINS.all) {
    const keys = whitelist[domain] || [];
    let xml;
    try {
      xml = execFileSync('defaults', ['export', domain, '-'], {
        encoding: 'utf8',
        timeout: PREFERENCE_READ_TIMEOUT_MS,
        maxBuffer: PREFERENCE_READ_MAX_BUFFER,
        windowsHide: true,
        stdio: ['ignore', 'pipe', 'pipe'],
      });
    } catch {
      domains[domain] = { domain, values: {}, error: DOMAIN_READ_ERROR };
      continue;
    }

    let root;
    try {
      root = parsePlistXml(xml);
    } catch {
      domains[domain] = { domain, values: {}, error: DOMAIN_PARSE_ERROR };
      continue;
    }
    if (!root || root.type !== 'dict' || !root.value) {
      domains[domain] = { domain, values: {}, error: DOMAIN_PARSE_ERROR };
      continue;
    }

    const values = {};
    for (const key of keys) {
      const node = root.value[key];
      if (!node) continue;
      const raw = rawFromPlistNode(node);
      if (raw) {
        values[key] = raw;
      } else {
        notes.push(`${domain}.${key} 的值类型不受支持，按 unknown 处理`);
      }
    }
    domains[domain] = { domain, values };
  }

  const durationMilliseconds = Date.now() - started;
  if (durationMilliseconds > PREFERENCE_READ_TIMEOUT_MS) {
    notes.push(
      `读取耗时 ${durationMilliseconds}ms，超过 ${PREFERENCE_READ_TIMEOUT_MS}ms 上限`,
    );
  }
  const failedDomains = Object.values(domains)
    .filter((domain) => typeof domain.error === 'string' && domain.error)
    .map((domain) => domain.domain)
    .sort();
  if (failedDomains.length) {
    notes.push(`读取失败的偏好域：${failedDomains.join('、')}`);
  }

  return {
    generation: 0,
    capturedAt: new Date().toISOString(),
    fresh:
      durationMilliseconds <= PREFERENCE_READ_TIMEOUT_MS && failedDomains.length === 0,
    durationMilliseconds,
    domains,
    notes,
  };
}

/**
 * 读真实系统偏好并评估；`available` 表示至少一个域读取成功，`error` 是首个域错误。
 * 这是 MCP 的独立诊断：读不到的域与 App 自己写入 runtime.json 的快照分开呈现。
 *
 * @param {any} config 归一化后的 v4 配置（gestures + engine.systemConflictPolicy）
 */
export function systemConflictSnapshot(config = {}) {
  const snapshot = readPreferenceSnapshot();
  const bindings = config && Array.isArray(config.gestures) ? config.gestures : [];
  const policy = config && config.engine && typeof config.engine.systemConflictPolicy === 'string'
    ? config.engine.systemConflictPolicy
    : 'systemFirst';
  const report = evaluateSystemConflicts(bindings, snapshot, policy);
  const domainNames = Object.keys(snapshot.domains);
  const available = domainNames.some((name) => !snapshot.domains[name].error);
  const error = domainNames
    .map((name) => snapshot.domains[name].error)
    .find((message) => typeof message === 'string' && message !== '') || null;
  return { ...report, available, error };
}

/* ------------------------------------------------------------------ */
/* 兼容导出：现有面板 / MCP 文案与 `defaults` 文本解析                 */
/* ------------------------------------------------------------------ */

/** OpenStep 风格的 `defaults read` 输出 → 普通对象。 */
export function parseDefaultsOutput(text) {
  const out = {};
  for (const line of String(text || '').split('\n')) {
    const match = line.match(/^\s*([A-Za-z0-9_]+)\s*=\s*(.*?);\s*$/);
    if (!match) continue;
    let value = match[2].trim();
    if (value.startsWith('"') && value.endsWith('"')) {
      value = value.slice(1, -1).replace(/\\"/g, '"');
    } else if (/^-?\d+$/.test(value)) {
      value = Number(value);
    } else if (value === 'true' || value === 'false') {
      value = value === 'true';
    }
    out[match[1]] = value;
  }
  return out;
}

/** 默认区域的中文名；自定义区域优先用配置里的 name。 */
const DEFAULT_REGION_NAMES = {
  'top-left': '左上',
  'top-right': '右上',
  'bottom-left': '左下',
  'bottom-right': '右下',
  center: '中间',
};

function regionName(id, regions) {
  if (id === undefined || id === null || id === '' || id === 'any') return '任意区域';
  const found = Array.isArray(regions) ? regions.find((region) => region && region.id === id) : null;
  if (found && typeof found.name === 'string' && found.name.trim() !== '') return found.name;
  return DEFAULT_REGION_NAMES[id] || id;
}

function asTrigger(input) {
  if (!input || typeof input !== 'object') return null;
  if (input.trigger && typeof input.trigger === 'object') return input.trigger;
  return input;
}

/**
 * 操作序列文案，例如「4 指 · 任意区域 · 横向滑动」「1 指 · 右上 · 轻压 · 1 击」。
 * @param {any} input 绑定（含 trigger）或 trigger 本身
 * @param {{id:string,name?:string}[]} [regions] 自定义区域，用于把 id 显示成中文名
 */
export function triggerLabel(input, regions = []) {
  const trigger = asTrigger(input);
  if (!trigger || typeof trigger !== 'object') return '手势';

  const parts = [];
  parts.push(Number.isInteger(trigger.fingers) ? `${trigger.fingers} 指` : '手势');
  parts.push(regionName(trigger.region, regions));
  parts.push((trigger.operations || []).map(o => [o.press === 'any' ? '' : o.press === 'light' ? '轻触' : '重触', o.systemPress === 'any' ? '' : o.systemPress === 'light' ? '轻按' : '重按', o.long ? '长' : '', o.swipe ? o.directions.join('/') : '接触'].filter(Boolean).join(' ')).join(' → '));
  return parts.join(' · ');
}