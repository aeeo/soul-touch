/**
 * 配置校验：Swift `ConfigValidator` 的 JavaScript 镜像（配置 v4）。
 *
 * 只做纯逻辑：不读文件、不依赖 zod、不碰系统设置。
 * 与 Swift 的分工一致——解码阶段的默认值在 normalize 里补齐，语义校验只负责
 * 拒绝越界与自相矛盾的组合。
 *
 * 返回 `{valid, errors, normalized, warnings, migrated}`：
 *   - errors 是数组，path 与 Swift 的 ConfigValidationError.path 同形；
 *   - normalized 在结构可归一化时尽量返回部分结果，方便调用方继续编辑；
 *     结构坏到无法归一化（JSON 坏、根不是对象）时为 null；
 *   - warnings 只提示不拒绝，文案与 Swift 一致；
 *   - migrated 固定为 false；不存在运行时迁移路径。
 */

import { SYSTEM_ACTION_IDS } from './actions.mjs';

export const VERSION = 4;

export const AXES = ['horizontal', 'vertical'];
export const DIRECTIONS = ['left', 'upLeft', 'up', 'upRight', 'right', 'downRight', 'down', 'downLeft'];
export const PRESS_LEVELS = ['any', 'light', 'hard'];
export const ACTION_TYPES = ['switcher', 'shortcut', 'system', 'app', 'url', 'run'];
export const SCOPES = ['appFirst', 'space', 'appOnly'];
export const SCREENS = ['pointer', 'main'];
export const SCROLL_MODES = ['windows', 'selector'];
export const POSITIONS = ['top', 'center', 'bottom'];
export const CARD_SIZES = ['small', 'medium', 'large'];

const FINGERS_RANGE = [1, 5];
const STEP_RANGE = [5, 25];
const MAX_CARDS_RANGE = [1, 50];
const COLUMNS_RANGE = [1, 12];
const ROWS_RANGE = [1, 8];
const REGION_COUNT_RANGE = [1, 12];
const REGION_EDGE_RANGE = [0, 1];
const REGION_SIZE_RANGE = [0.08, 1];
const OVERLAP_EPSILON = 0.001;

/** 触控板阈值：key → [下限, 上限, 单位]。顺序与 Swift `TrackpadThresholds` 一致。 */
export const THRESHOLD_SPECS = [
  ['multiTapMs', 120, 700, '毫秒', true],
  ['holdMs', 250, 1600, '毫秒', true],
  ['swipeMillimeters', 3, 30, '毫米', true],
  ['dragMillimeters', 5, 50, '毫米', true],
  ['pinchRatio', 0.05, 0.6, '', false],
  ['rotateDegrees', 5, 60, '度', true],
  ['pressureLight', 0.05, 0.9, '', false],
  ['pressureHard', 0.1, 1, '', false],
  ['palmTravelRatio', 0.1, 0.9, '', false],
  ['pressureRawMax', 10, 1000, '', true],
];

const DEFAULT_SIZE_MILLIMETERS = { width: 157, height: 97 };
const DEFAULT_REGIONS = [
  { id: 'top-left', name: '左上', x: 0, y: 0, width: 0.22, height: 0.22 },
  { id: 'top', name: '上', x: 0.22, y: 0, width: 0.56, height: 0.22 },
  { id: 'top-right', name: '右上', x: 0.78, y: 0, width: 0.22, height: 0.22 },
  { id: 'left', name: '左', x: 0, y: 0.22, width: 0.22, height: 0.56 },
  { id: 'center', name: '中间', x: 0.22, y: 0.22, width: 0.56, height: 0.56 },
  { id: 'right', name: '右', x: 0.78, y: 0.22, width: 0.22, height: 0.56 },
  { id: 'bottom-left', name: '左下', x: 0, y: 0.78, width: 0.22, height: 0.22 },
  { id: 'bottom', name: '下', x: 0.22, y: 0.78, width: 0.56, height: 0.22 },
  { id: 'bottom-right', name: '右下', x: 0.78, y: 0.78, width: 0.22, height: 0.22 },
];
const DEFAULT_THRESHOLDS = {
  multiTapMs: 300,
  holdMs: 500,
  swipeMillimeters: 6,
  dragMillimeters: 12,
  pinchRatio: 0.18,
  rotateDegrees: 18,
  pressureLight: 0.35,
  pressureHard: 0.75,
  palmTravelRatio: 0.33,
  pressureRawMax: 100,
};
const DEFAULT_SWITCHER = {
  scope: 'appFirst',
  wrap: false,
  scrollMode: 'windows',
  stepMillimeters: 10,
  quickFlick: true,
  screen: 'pointer',
  position: 'center',
  thumbnails: true,
  includeMinimized: false,
  maxCards: 12,
  showTitles: true,
  groupByApp: true,
  columns: 7,
  rows: 4,
  cardSize: 'medium',
};
export const SYSTEM_CONFLICT_POLICIES = ['systemFirst', 'warnOnly'];
const DEFAULT_ENGINE = {
  enabled: true,
  blockScrollWhileSwiping: false,
  enableOneFinger: false,
  enableTwoFinger: false,
  systemConflictPolicy: 'systemFirst',
};

/** 默认触控板配置（只读参考；normalize 每次返回独立副本）。 */
export const DEFAULT_TRACKPAD = {
  sizeMillimeters: DEFAULT_SIZE_MILLIMETERS,
  regions: DEFAULT_REGIONS,
  thresholds: DEFAULT_THRESHOLDS,
};

const isObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const isBlank = (v) => typeof v !== 'string' || v.trim() === '';
const isNumber = (v) => typeof v === 'number' && Number.isFinite(v);
const inRange = (v, [lo, hi]) => isNumber(v) && v >= lo && v <= hi;
const inIntRange = (v, [lo, hi]) => Number.isInteger(v) && v >= lo && v <= hi;
const clone = (v) => JSON.parse(JSON.stringify(v));

function push(errors, path, message) {
  errors.push({ path, message });
}

/* ------------------------------------------------------------------ */
/* 归一化（对应 Swift Codable 解码 + 默认值）                          */
/* ------------------------------------------------------------------ */

function pickBoolean(obj, key, path, fallback, errors) {
  if (!(key in obj) || obj[key] === null || obj[key] === undefined) return fallback;
  if (typeof obj[key] !== 'boolean') {
    push(errors, path, '必须是 true 或 false');
    return fallback;
  }
  return obj[key];
}

function pickInteger(obj, key, path, fallback, errors) {
  if (!(key in obj) || obj[key] === null || obj[key] === undefined) return fallback;
  if (!Number.isInteger(obj[key])) {
    push(errors, path, '必须是整数');
    return fallback;
  }
  return obj[key];
}

function pickNumber(obj, key, path, fallback, errors) {
  if (!(key in obj) || obj[key] === null || obj[key] === undefined) return fallback;
  if (!isNumber(obj[key])) {
    push(errors, path, '必须是数字');
    return fallback;
  }
  return obj[key];
}

function pickEnum(obj, key, path, allowed, fallback, errors) {
  if (!(key in obj) || obj[key] === null || obj[key] === undefined) return fallback;
  if (typeof obj[key] !== 'string' || !allowed.includes(obj[key])) {
    push(errors, path, `${key} 只能是 ${allowed.join(' / ')}`);
    return fallback;
  }
  return obj[key];
}

function pickString(obj, key, path, fallback, errors, required = false) {
  if (!(key in obj) || obj[key] === null || obj[key] === undefined) {
    if (required) push(errors, path, `缺少 ${key}`);
    return fallback;
  }
  if (typeof obj[key] !== 'string') {
    push(errors, path, `${key} 必须是字符串`);
    return fallback;
  }
  return obj[key];
}

function normalizeEngine(raw, errors) {
  const out = { ...DEFAULT_ENGINE };
  if (raw === undefined || raw === null) return out;
  if (!isObject(raw)) {
    push(errors, 'engine', '必须是对象');
    return out;
  }
  out.enabled = pickBoolean(raw, 'enabled', 'engine.enabled', out.enabled, errors);
  out.blockScrollWhileSwiping = pickBoolean(
    raw,
    'blockScrollWhileSwiping',
    'engine.blockScrollWhileSwiping',
    out.blockScrollWhileSwiping,
    errors,
  );
  out.enableOneFinger = pickBoolean(
    raw,
    'enableOneFinger',
    'engine.enableOneFinger',
    out.enableOneFinger,
    errors,
  );
  out.enableTwoFinger = pickBoolean(
    raw,
    'enableTwoFinger',
    'engine.enableTwoFinger',
    out.enableTwoFinger,
    errors,
  );
  out.systemConflictPolicy = pickEnum(
    raw,
    'systemConflictPolicy',
    'engine.systemConflictPolicy',
    SYSTEM_CONFLICT_POLICIES,
    out.systemConflictPolicy,
    errors,
  );
  return out;
}

function normalizeSwitcher(raw, errors) {
  const out = { ...DEFAULT_SWITCHER };
  if (raw === undefined || raw === null) return out;
  if (!isObject(raw)) {
    push(errors, 'switcher', '必须是对象');
    return out;
  }
  out.scope = pickEnum(raw, 'scope', 'switcher.scope', SCOPES, out.scope, errors);
  out.wrap = pickBoolean(raw, 'wrap', 'switcher.wrap', out.wrap, errors);
  out.scrollMode = pickEnum(
    raw,
    'scrollMode',
    'switcher.scrollMode',
    SCROLL_MODES,
    out.scrollMode,
    errors,
  );
  out.stepMillimeters = pickInteger(
    raw,
    'stepMillimeters',
    'switcher.stepMillimeters',
    out.stepMillimeters,
    errors,
  );
  out.quickFlick = pickBoolean(raw, 'quickFlick', 'switcher.quickFlick', out.quickFlick, errors);
  out.screen = pickEnum(raw, 'screen', 'switcher.screen', SCREENS, out.screen, errors);
  out.position = pickEnum(
    raw,
    'position',
    'switcher.position',
    POSITIONS,
    out.position,
    errors,
  );
  out.thumbnails = pickBoolean(raw, 'thumbnails', 'switcher.thumbnails', out.thumbnails, errors);
  out.includeMinimized = pickBoolean(
    raw,
    'includeMinimized',
    'switcher.includeMinimized',
    out.includeMinimized,
    errors,
  );
  out.maxCards = pickInteger(raw, 'maxCards', 'switcher.maxCards', out.maxCards, errors);
  out.showTitles = pickBoolean(raw, 'showTitles', 'switcher.showTitles', out.showTitles, errors);
  out.groupByApp = pickBoolean(raw, 'groupByApp', 'switcher.groupByApp', out.groupByApp, errors);
  out.columns = pickInteger(raw, 'columns', 'switcher.columns', out.columns, errors);
  out.rows = pickInteger(raw, 'rows', 'switcher.rows', out.rows, errors);
  out.cardSize = pickEnum(raw, 'cardSize', 'switcher.cardSize', CARD_SIZES, out.cardSize, errors);
  return out;
}

function normalizeSizeMillimeters(raw, errors) {
  const out = { ...DEFAULT_SIZE_MILLIMETERS };
  if (raw === undefined || raw === null) return out;
  if (!isObject(raw)) {
    push(errors, 'trackpad.sizeMillimeters', '必须是对象');
    return out;
  }
  out.width = pickNumber(
    raw,
    'width',
    'trackpad.sizeMillimeters.width',
    out.width,
    errors,
  );
  out.height = pickNumber(
    raw,
    'height',
    'trackpad.sizeMillimeters.height',
    out.height,
    errors,
  );
  return out;
}

function normalizeRegions(raw, errors) {
  if (raw === undefined || raw === null) return clone(DEFAULT_REGIONS);
  if (!Array.isArray(raw)) {
    push(errors, 'trackpad.regions', '必须是数组');
    return [];
  }
  return raw.map((region, index) => {
    const path = `trackpad.regions[${index}]`;
    if (!isObject(region)) {
      push(errors, path, '必须是对象');
      return { id: '', name: '', x: 0, y: 0, width: 0, height: 0 };
    }
    return {
      id: pickString(region, 'id', `${path}.id`, '', errors, true),
      name: pickString(region, 'name', `${path}.name`, '', errors),
      x: pickNumber(region, 'x', `${path}.x`, 0, errors),
      y: pickNumber(region, 'y', `${path}.y`, 0, errors),
      width: pickNumber(region, 'width', `${path}.width`, 0, errors),
      height: pickNumber(region, 'height', `${path}.height`, 0, errors),
    };
  });
}

function normalizeThresholds(raw, errors) {
  const out = { ...DEFAULT_THRESHOLDS };
  if (raw === undefined || raw === null) return out;
  if (!isObject(raw)) {
    push(errors, 'trackpad.thresholds', '必须是对象');
    return out;
  }
  for (const [key] of THRESHOLD_SPECS) {
    out[key] = pickNumber(raw, key, `trackpad.thresholds.${key}`, out[key], errors);
  }
  // `stepMillimeters` 只属于 switcher；thresholds 里的同名字段被忽略。
  return out;
}

function normalizeTrackpad(raw, errors) {
  const out = {
    sizeMillimeters: { ...DEFAULT_SIZE_MILLIMETERS },
    regions: clone(DEFAULT_REGIONS),
    thresholds: { ...DEFAULT_THRESHOLDS },
  };
  if (raw === undefined || raw === null) return out;
  if (!isObject(raw)) {
    push(errors, 'trackpad', '必须是对象');
    return out;
  }
  out.sizeMillimeters = normalizeSizeMillimeters(raw.sizeMillimeters, errors);
  out.regions = normalizeRegions(raw.regions, errors);
  out.thresholds = normalizeThresholds(raw.thresholds, errors);
  return out;
}

function normalizeArgs(raw, path, errors) {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) {
    push(errors, path, '必须是字符串数组');
    return [];
  }
  const args = [];
  raw.forEach((value, index) => {
    if (typeof value !== 'string') push(errors, `${path}[${index}]`, '必须是字符串');
    else args.push(value);
  });
  return args;
}

function normalizeAction(raw, path, errors) {
  if (raw === undefined || raw === null) {
    push(errors, path, '缺少 action');
    return null;
  }
  if (!isObject(raw)) {
    push(errors, path, 'action 必须是对象');
    return null;
  }
  if (typeof raw.type !== 'string' || raw.type === '') {
    push(errors, `${path}.type`, '缺少动作类型 type');
    return null;
  }

  switch (raw.type) {
    case 'switcher':
      return { type: 'switcher' };
    case 'shortcut':
      return {
        type: 'shortcut',
        keys: pickString(raw, 'keys', `${path}.keys`, '', errors, true),
      };
    case 'system':
      return {
        type: 'system',
        name: pickString(raw, 'name', `${path}.name`, '', errors, true),
      };
    case 'app':
      return {
        type: 'app',
        bundleId: pickString(raw, 'bundleId', `${path}.bundleId`, '', errors, true),
      };
    case 'url':
      return {
        type: 'url',
        url: pickString(raw, 'url', `${path}.url`, '', errors, true),
      };
    case 'run':
      return {
        type: 'run',
        program: pickString(raw, 'program', `${path}.program`, '', errors, true),
        args: normalizeArgs(raw.args, `${path}.args`, errors),
      };
    default:
      // Swift 在解码阶段就抛「未知的手势动作类型」。
      push(errors, `${path}.type`, `未知的手势动作类型: ${raw.type}`);
      return null;
  }
}

/** 每种 pattern 允许出现的字段；其余字段一律视为硬错误。 */
function normalizeOperation(raw, path, errors) {
  if (!isObject(raw)) { push(errors, path, '操作必须是对象'); return null; }
  for (const field of ['press', 'systemPress', 'long', 'swipe', 'directions']) {
    if (!(field in raw) || raw[field] === null) push(errors, `${path}.${field}`, `缺少 ${field}`);
  }
  for (const key of Object.keys(raw)) if (!['press', 'systemPress', 'long', 'swipe', 'directions'].includes(key))
    push(errors, `${path}.${key}`, '未知操作字段');
  const directions = Array.isArray(raw.directions) ? raw.directions : [];
  if (!Array.isArray(raw.directions) || directions.some(d => !DIRECTIONS.includes(d)))
    push(errors, `${path}.directions`, '方向必须是八向数组');
  return {
    press: pickEnum(raw, 'press', `${path}.press`, PRESS_LEVELS, 'any', errors),
    systemPress: pickEnum(raw, 'systemPress', `${path}.systemPress`, PRESS_LEVELS, 'any', errors),
    long: pickBoolean(raw, 'long', `${path}.long`, false, errors),
    swipe: pickBoolean(raw, 'swipe', `${path}.swipe`, false, errors), directions,
  };
}

function normalizeTrigger(raw, path, errors) {
  if (!isObject(raw)) { push(errors, path, '缺少 trigger 对象'); return null; }
  if (!Array.isArray(raw.operations)) push(errors, `${path}.operations`, '缺少操作序列数组');
  if (!('region' in raw) || raw.region === null) push(errors, `${path}.region`, '缺少 region');
  for (const key of Object.keys(raw)) if (!['fingers', 'region', 'operations'].includes(key)) push(errors, `${path}.${key}`, '未知触发器字段');
  return {
    fingers: pickInteger(raw, 'fingers', `${path}.fingers`, 0, errors),
    region: pickString(raw, 'region', `${path}.region`, 'any', errors),
    operations: (Array.isArray(raw.operations) ? raw.operations : []).map((o, i) => normalizeOperation(o, `${path}.operations[${i}]`, errors)),
  };
}

function normalizeBinding(raw, index, errors) {
  const path = `gestures[${index}]`;
  if (!isObject(raw)) {
    push(errors, path, '必须是对象');
    return { id: '', enabled: true, trigger: null, action: null };
  }

  return {
    id: pickString(raw, 'id', `${path}.id`, '', errors, true),
    enabled: pickBoolean(raw, 'enabled', `${path}.enabled`, true, errors),
    trigger: normalizeTrigger(raw.trigger, `${path}.trigger`, errors),
    action: normalizeAction(raw.action, `${path}.action`, errors),
  };
}

function normalizeGestures(raw, errors) {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) {
    push(errors, 'gestures', '必须是数组');
    return [];
  }
  return raw.map((binding, index) => normalizeBinding(binding, index, errors));
}

export function normalizeConfig(raw) {
  const errors = [];
  if (!isObject(raw)) {
    push(errors, '', '配置必须是 JSON 对象');
    return { value: null, errors, migrated: false };
  }

  const source = raw;
  const migrated = false;
  const value = {
    version: pickInteger(source, 'version', 'version', 0, errors),
    engine: normalizeEngine(source.engine, errors),
    trackpad: normalizeTrackpad(source.trackpad, errors),
    switcher: normalizeSwitcher(source.switcher, errors),
    gestures: normalizeGestures(source.gestures, errors),
  };
  return { value, errors, migrated };
}

/* ------------------------------------------------------------------ */
/* 语义校验（对应 Swift ConfigValidator.validate）                     */
/* ------------------------------------------------------------------ */

function isHttpUrl(value) {
  if (typeof value !== 'string' || value.trim() === '') return false;
  try {
    const url = new URL(value);
    return url.protocol === 'http:' || url.protocol === 'https:';
  } catch {
    return false;
  }
}

function validateAction(action, path, errors) {
  if (!action) {
    push(errors, path, '缺少 action');
    return;
  }
  switch (action.type) {
    case 'switcher':
      break;
    case 'shortcut':
      if (isBlank(action.keys)) push(errors, `${path}.keys`, '快捷键不能为空');
      break;
    case 'system':
      if (!SYSTEM_ACTION_IDS.includes(action.name))
        push(errors, `${path}.name`, `不支持的系统动作「${action.name}」`);
      break;
    case 'app':
      if (isBlank(action.bundleId)) push(errors, `${path}.bundleId`, 'bundleId 不能为空');
      break;
    case 'url':
      if (!isHttpUrl(action.url)) push(errors, `${path}.url`, 'url 必须是合法的 http(s) URL');
      break;
    case 'run':
      if (isBlank(action.program)) push(errors, `${path}.program`, 'program 不能为空');
      break;
    default:
      break;
  }
}

function validateTrackpad(config, errors) {
  const regions =
    config.trackpad && Array.isArray(config.trackpad.regions) ? config.trackpad.regions : [];

  if (regions.length === 0) {
    push(errors, 'trackpad.regions', '至少需要一个区域');
  } else if (regions.length > REGION_COUNT_RANGE[1]) {
    push(
      errors,
      'trackpad.regions',
      `区域最多 ${REGION_COUNT_RANGE[1]} 个，当前有 ${regions.length} 个`,
    );
  }

  const seen = new Map();
  regions.forEach((region, index) => {
    const path = `trackpad.regions[${index}]`;
    const id = region.id;
    if (isBlank(id)) {
      push(errors, `${path}.id`, '区域 id 不能为空');
    } else if (id === 'any') {
      push(errors, `${path}.id`, '区域 id 不能是保留值 any');
    } else if (seen.has(id)) {
      push(errors, `${path}.id`, `区域 id「${id}」与 trackpad.regions[${seen.get(id)}] 重复`);
    } else {
      seen.set(id, index);
    }

    if (isBlank(region.name)) {
      push(errors, `${path}.name`, '区域名称不能为空');
    }

    const { x, y, width, height } = region;
    if (!inRange(x, REGION_EDGE_RANGE))
      push(errors, `${path}.x`, `区域 x 必须在 0...1 之间，当前为 ${x}`);
    if (!inRange(y, REGION_EDGE_RANGE))
      push(errors, `${path}.y`, `区域 y 必须在 0...1 之间，当前为 ${y}`);
    if (!inRange(width, REGION_SIZE_RANGE))
      push(
        errors,
        `${path}.width`,
        `区域宽度必须在 ${REGION_SIZE_RANGE[0]}...${REGION_SIZE_RANGE[1]} 之间，当前为 ${width}`,
      );
    if (!inRange(height, REGION_SIZE_RANGE))
      push(
        errors,
        `${path}.height`,
        `区域高度必须在 ${REGION_SIZE_RANGE[0]}...${REGION_SIZE_RANGE[1]} 之间，当前为 ${height}`,
      );

    if (isNumber(x) && isNumber(width) && x + width > 1)
      push(errors, `${path}.width`, `区域超出右边界：x + width 不能超过 1（当前 ${x} + ${width}）`);
    if (isNumber(y) && isNumber(height) && y + height > 1)
      push(errors, `${path}.height`, `区域超出下边界：y + height 不能超过 1（当前 ${y} + ${height}）`);
  });

  const label = (region) => (isBlank(region.name) ? region.id || '未命名' : region.name);
  for (let i = 0; i < regions.length; i += 1) {
    for (let j = i + 1; j < regions.length; j += 1) {
      const a = regions[i];
      const b = regions[j];
      if (![a.x, a.y, a.width, a.height, b.x, b.y, b.width, b.height].every(isNumber)) continue;
      const overlapWidth = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
      const overlapHeight = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y);
      if (overlapWidth > OVERLAP_EPSILON && overlapHeight > OVERLAP_EPSILON) {
        push(errors, 'trackpad.regions', `区域「${label(a)}」与「${label(b)}」有重叠`);
      }
    }
  }

  const size = config.trackpad.sizeMillimeters;
  if (!inRange(size.width, [80, 250])) {
    push(errors, 'trackpad.sizeMillimeters.width', `触控板宽度必须在 80...250 毫米之间，当前为 ${size.width}`);
  }
  if (!inRange(size.height, [50, 180])) {
    push(errors, 'trackpad.sizeMillimeters.height', `触控板高度必须在 50...180 毫米之间，当前为 ${size.height}`);
  }

  const thresholds = config.trackpad.thresholds;
  for (const [key, lo, hi, unit, integer] of THRESHOLD_SPECS) {
    const value = thresholds[key];
    if (integer && isNumber(value) && !Number.isInteger(value)) {
      push(errors, `trackpad.thresholds.${key}`, `阈值 ${key} 必须是整数，当前为 ${value}`);
      continue;
    }
    if (!inRange(value, [lo, hi])) {
      const rangeText = unit ? `${lo}...${hi} ${unit}` : `${lo}...${hi}`;
      push(errors, `trackpad.thresholds.${key}`, `阈值 ${key} 必须在 ${rangeText}之间，当前为 ${value}`);
    }
  }
  if (isNumber(thresholds.pressureLight) && isNumber(thresholds.pressureHard)) {
    if (thresholds.pressureHard <= thresholds.pressureLight) {
      push(
        errors,
        'trackpad.thresholds.pressureHard',
        `pressureHard（${thresholds.pressureHard}）必须大于 pressureLight（${thresholds.pressureLight}）`,
      );
    }
  }
}

const opKey = o => `${o.press}/${o.systemPress}/${o.long}/${o.swipe}/${[...o.directions].sort().join(',')}`;
const equalOp = (a, b) => opKey(a) === opKey(b);
export const operationSubset = (a, b) => a.swipe === b.swipe
  && (b.press === 'any' || a.press === b.press) && (b.systemPress === 'any' || a.systemPress === b.systemPress)
  && (a.swipe ? ((!b.long || a.long) && a.directions.every(d => b.directions.includes(d))) : a.long === b.long);
export const operationsOverlap = (a, b) => a.swipe === b.swipe
  && (a.press === 'any' || b.press === 'any' || a.press === b.press)
  && (a.systemPress === 'any' || b.systemPress === 'any' || a.systemPress === b.systemPress)
  && (a.swipe ? a.directions.some(d => b.directions.includes(d)) : a.long === b.long);

function validateGestures(config, errors) {
  if (!config.gestures.length) { push(errors, 'gestures', '至少需要一条手势绑定'); return; }
  const ids = new Set(), regions = new Set(config.trackpad.regions.map(r => r.id));
  let switchers = 0;
  for (const [i, binding] of config.gestures.entries()) {
    const path = `gestures[${i}]`, t = binding.trigger;
    if (isBlank(binding.id) || ids.has(binding.id)) push(errors, `${path}.id`, '手势 id 为空或重复');
    ids.add(binding.id);
    if (!t) continue;
    if (!inIntRange(t.fingers, FINGERS_RANGE)) push(errors, `${path}.trigger.fingers`, '手指数必须在 1...5');
    if (t.region !== 'any' && !regions.has(t.region)) push(errors, `${path}.trigger.region`, '区域不存在');
    const ops = t.operations;
    if (!ops || ops.some(o => !o)) continue;
    if (ops.length < 1 || ops.length > 3) push(errors, `${path}.trigger.operations`, '操作次数必须为 1/2/3');
    ops.forEach((o, index) => {
      if (o.swipe ? (!o.directions.length || new Set(o.directions).size !== o.directions.length) : o.directions.length)
        push(errors, `${path}.trigger.operations[${index}].directions`, '滑动至少选一个方向且不能重复；非滑动不得保留方向');
      if (index < ops.length - 1 && o.swipe) push(errors, `${path}.trigger.operations`, '只有最后操作可以滑动');
    });
    if (ops.length === 3 && !equalOp(ops[0], ops[1])) push(errors, `${path}.trigger.operations`, '前面操作必须共用条件');
    if (binding.action) validateAction(binding.action, `${path}.action`, errors);
    if (binding.action?.type === 'switcher') {
      if (binding.enabled) switchers++;
      const o = ops[0];
      if (ops.length !== 1 || !o || !o.swipe || o.long || o.press !== 'any' || o.systemPress !== 'any'
        || !['left,right', 'down,up'].includes([...o.directions].sort().join(',')))
        push(errors, `${path}.trigger.operations`, '窗口切换器需要单次普通滑动、不限力度、左右或上下成对方向');
    }
  }
  const enabled = config.gestures.filter(b => b.enabled && b.trigger?.operations.length && b.trigger.operations.every(Boolean));
  for (const [i, a] of enabled.entries()) for (const b of enabled.slice(i + 1)) {
    const x = a.trigger, y = b.trigger;
    if (x.fingers !== y.fingers || x.region !== y.region || x.operations.length !== y.operations.length) continue;
    if (!x.operations.every((o, k) => operationsOverlap(o, y.operations[k]))) continue;
    const ab = x.operations.every((o, k) => operationSubset(o, y.operations[k]));
    const ba = y.operations.every((o, k) => operationSubset(o, x.operations[k]));
    if (ab === ba) push(errors, 'gestures', `手势「${a.id}」与「${b.id}」的条件交叉或重复`);
  }
  if (switchers > 1) push(errors, 'gestures', '最多只能启用一条窗口切换器绑定');
}

function semanticErrors(config) {
  const errors = [];

  if (config.version !== VERSION) push(errors, 'version', '只支持操作序列配置版本 4，请重新配置手势');
  if (!inIntRange(config.switcher.stepMillimeters, STEP_RANGE)) {
    push(
      errors,
      'switcher.stepMillimeters',
      `步长必须在 ${STEP_RANGE[0]}...${STEP_RANGE[1]} 毫米之间，当前为 ${config.switcher.stepMillimeters}`,
    );
  }
  if (!inIntRange(config.switcher.maxCards, MAX_CARDS_RANGE)) {
    push(
      errors,
      'switcher.maxCards',
      `卡片上限必须在 ${MAX_CARDS_RANGE[0]}...${MAX_CARDS_RANGE[1]} 之间，当前为 ${config.switcher.maxCards}`,
    );
  }
  if (!inIntRange(config.switcher.columns, COLUMNS_RANGE)) {
    push(
      errors,
      'switcher.columns',
      `可见列数必须在 ${COLUMNS_RANGE[0]}...${COLUMNS_RANGE[1]} 之间，当前为 ${config.switcher.columns}`,
    );
  }
  if (!inIntRange(config.switcher.rows, ROWS_RANGE)) {
    push(
      errors,
      'switcher.rows',
      `可见行数必须在 ${ROWS_RANGE[0]}...${ROWS_RANGE[1]} 之间，当前为 ${config.switcher.rows}`,
    );
  }

  validateTrackpad(config, errors);
  validateGestures(config, errors);
  return errors;
}

/** 只提示、不拒绝：与 Swift `ConfigValidator.warnings(for:)` 对齐。 */
export function warningsFor(config) {
  const warnings = [];
  for (const [index, b] of (config?.gestures || []).entries()) {
    if (!b.enabled || !b.trigger) continue;
    const t = b.trigger, path = `gestures[${index}]`;
    if (t.fingers === 3) warnings.push(`${path}: 3 指手势可能与系统三指手势（含三指拖移）同时执行`);
    if (t.fingers === 4 && t.operations?.some(o => o?.swipe && o.directions.some(d => ['up', 'down'].includes(d))))
      warnings.push(`${path}: 4 指垂直滑动可能与 Mission Control 或 App Exposé 同时执行`);
    if (t.operations?.some(o => o?.systemPress !== 'any')) warnings.push(`${path}: 系统按压可能与系统点按/用力点按同时执行，请检查系统设置`);
    if (t.fingers <= 2) warnings.push(`${path}: ${t.fingers} 指手势可能与原生点击/滚动同时执行`);
  }
  return warnings;
}

/**
 * @param {unknown} input 配置对象，或 JSON 文本
 * @returns {{valid:boolean, errors:{path:string,message:string}[], normalized:any|null,
 *   warnings:string[], migrated:boolean}}
 */
export function validateConfig(input) {
  let raw = input;
  if (typeof raw === 'string') {
    try {
      raw = JSON.parse(raw);
    } catch (e) {
      return {
        valid: false,
        errors: [{ path: '', message: `JSON 解析失败：${e.message}` }],
        normalized: null,
        warnings: [],
        migrated: false,
      };
    }
  }

  const { value, errors, migrated } = normalizeConfig(raw);
  if (errors.length) {
    return {
      valid: false,
      errors,
      normalized: value,
      warnings: value ? warningsFor(value) : [],
      migrated,
    };
  }

  errors.push(...semanticErrors(value));
  return {
    valid: errors.length === 0,
    errors,
    normalized: value,
    warnings: warningsFor(value),
    migrated,
  };
}