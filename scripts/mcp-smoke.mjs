/**
 * soul-touch MCP 工具的回归（配置 v4）：直接 import mcp/tools.mjs，用临时目录重定向
 * SOULTOUCH_CONFIG / SOULTOUCH_RUNTIME / SOULTOUCH_STATE，不碰真实用户配置。
 *
 * 跑法：node --test soul-touch/scripts/mcp-smoke.mjs
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { once } from 'node:events';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'soultouch-mcp-smoke-'));

process.env.SOULTOUCH_CONFIG = path.join(tmp, 'config.json');
process.env.SOULTOUCH_RUNTIME = path.join(tmp, 'runtime.json');
process.env.SOULTOUCH_STATE = path.join(tmp, 'state.json');

const { tools } = await import('../mcp/tools.mjs');
const { validateConfig, normalizeConfig, VERSION } = await import(
  '../lib/validator.mjs'
);
const { ACTIONS, SYSTEM_ACTION_IDS } = await import('../lib/actions.mjs');
const { PRESETS } = await import('../lib/presets.mjs');
const { evaluateSystemConflicts } = await import('../lib/conflicts.mjs');
const { readConfig } = await import('../lib/config.mjs');
const { resolvePaths } = await import('../lib/paths.mjs');

const configPath = process.env.SOULTOUCH_CONFIG;
const runtimePath = process.env.SOULTOUCH_RUNTIME;
const backupDir = path.join(tmp, 'backups');
const example = JSON.parse(fs.readFileSync(path.join(root, 'config.example.json'), 'utf8'));
const clone = (value) => JSON.parse(JSON.stringify(value));

/** 与 Swift `SystemConflictReport` 同名的字段；MCP 的 conflicts 必须一个不少。 */
const REPORT_KEYS = [
  'policy',
  'snapshotGeneration',
  'capturedAt',
  'evaluatedAt',
  'fresh',
  'deviceScope',
  'deviceScopeNote',
  'settings',
  'assessments',
  'blockedBindingIds',
  'riskCoverage',
  'domainErrors',
  'snapshotNotes',
];
const readWritten = () => JSON.parse(fs.readFileSync(configPath, 'utf8'));
const listBackups = () =>
  fs.existsSync(backupDir)
    ? fs.readdirSync(backupDir).filter((name) => name.endsWith('.json')).sort()
    : [];

async function call(name, args = {}) {
  const tool = tools.find((item) => item.name === name);
  assert.ok(tool, `缺少工具 ${name}`);
  return tool.handler(args);
}

function expectPath(result, expected) {
  assert.equal(result.valid, false);
  assert.ok(
    result.errors.some((error) => error.path === expected),
    `期望错误路径 ${expected}，实际：${JSON.stringify(result.errors)}`,
  );
}

function triggerOf(fingers, pattern, extra = {}) {
  const o = {press: extra.press || 'any', systemPress: extra.systemPress || 'any', long: pattern.type === 'hold', swipe: pattern.type === 'swipe', directions: []};
  if (o.swipe) o.directions = pattern.direction ? [pattern.direction] : pattern.axis === 'horizontal' ? ['left', 'right'] : ['up', 'down'];
  return { fingers, region: extra.region || 'any', operations: Array.from({length: pattern.type === 'tap' ? pattern.count ?? 1 : 1}, () => clone(o)) };
}

function bindingOf(id, trigger, action, enabled = true) {
  return { id, enabled, trigger, action };
}

function oneGestureConfig(gesture, extra = {}) {
  return { version: 4, gestures: [gesture], ...extra };
}

test.after(() => {
  fs.rmSync(tmp, { recursive: true, force: true });
});

test('导出 8 个 soultouch_ 工具', () => {
  assert.deepEqual(
    tools.map((tool) => tool.name).sort(),
    [
      'soultouch_actions',
      'soultouch_config_get',
      'soultouch_config_reset',
      'soultouch_config_set',
      'soultouch_config_validate',
      'soultouch_doctor',
      'soultouch_open',
      'soultouch_status',
    ],
  );
  for (const tool of tools) {
    assert.equal(typeof tool.handler, 'function');
    assert.ok(tool.inputSchema && tool.inputSchema.type === 'object');
  }
});

test('config_get：文件不存在时不创建，返回 v4 默认模板', async () => {
  const result = await call('soultouch_config_get');
  assert.equal(result.path, configPath);
  assert.equal(result.exists, false);
  assert.equal(result.raw, null);
  assert.equal(result.parsed, null);
  assert.deepEqual(result.errors, []);
  assert.equal(result.defaults.version, 4);
  assert.deepEqual(result.defaults, example);
  assert.equal(fs.existsSync(configPath), false);
});

test('config_validate：默认模板与 v4 最小配置都通过，且不落盘', async () => {
  const result = await call('soultouch_config_validate', { config: example });
  assert.equal(result.valid, true);
  assert.deepEqual(result.errors, []);
  assert.equal(result.migrated, false);
  assert.deepEqual(result.normalized, example);
  // 两条 4 指垂直 + 一条 3 指 + 一条重压。
  assert.equal(result.warnings.length, 3);
  assert.ok(result.warnings.some((warning) => warning.includes('Mission Control')));
  assert.ok(result.warnings.some((warning) => warning.includes('App Exposé')));
  assert.ok(result.warnings.some((warning) => warning.includes('三指')));

  const minimal = oneGestureConfig(
    bindingOf(
      'g',
      triggerOf(4, { type: 'swipe', direction: 'left' }),
      { type: 'shortcut', keys: 'ctrl+left' },
    ),
  );
  const filled = await call('soultouch_config_validate', { config: minimal });
  assert.equal(filled.valid, true);
  assert.equal(filled.migrated, false);
  assert.deepEqual(filled.normalized.engine, {
    enabled: true,
    blockScrollWhileSwiping: false,
    enableOneFinger: false,
    enableTwoFinger: false,
    systemConflictPolicy: 'systemFirst',
  });
  assert.deepEqual(filled.normalized.trackpad, example.trackpad);
  assert.deepEqual(filled.normalized.switcher, example.switcher);
  assert.deepEqual(filled.normalized.gestures[0].trigger, triggerOf(4, {type: 'swipe', direction: 'left'}));
  assert.equal(fs.existsSync(configPath), false, 'validate 不能写文件');

  const ignoredStep = clone(example);
  ignoredStep.trackpad.thresholds.stepMillimeters = 7;
  const ignored = await call('soultouch_config_validate', { config: ignoredStep });
  assert.equal(ignored.valid, true);
  assert.equal('stepMillimeters' in ignored.normalized.trackpad.thresholds, false);
});

test('config_validate：坏 JSON 与结构错误', async () => {
  const badJson = await call('soultouch_config_validate', { raw: '{oops' });
  assert.equal(badJson.valid, false);
  assert.equal(badJson.normalized, null);
  assert.equal(badJson.migrated, false);
  assert.match(badJson.errors[0].message, /JSON/);

  const missingTrigger = clone(example);
  delete missingTrigger.gestures[0].trigger;
  expectPath(
    await call('soultouch_config_validate', { config: missingTrigger }),
    'gestures[0].trigger',
  );

  const badAction = clone(example);
  badAction.gestures[1].action = { type: 'notify', keys: 'x' };
  expectPath(await call('soultouch_config_validate', { config: badAction }), 'gestures[1].action.type');
});

test('config_validate：区域越界、重复与重叠', async () => {
  const cases = [
    ['空区域', (config) => { config.trackpad.regions = []; }, 'trackpad.regions'],
    [
      '区域过多',
      (config) => {
        config.trackpad.regions = Array.from({ length: 13 }, (_, index) => ({
          id: `r${index}`,
          name: `区${index}`,
          x: 0,
          y: 0,
          width: 0.08,
          height: 0.08,
        }));
      },
      'trackpad.regions',
    ],
    ['区域 id 空', (config) => { config.trackpad.regions[0].id = ' '; }, 'trackpad.regions[0].id'],
    ['区域 id any', (config) => { config.trackpad.regions[0].id = 'any'; }, 'trackpad.regions[0].id'],
    ['区域 id 重复', (config) => { config.trackpad.regions[1].id = config.trackpad.regions[0].id; }, 'trackpad.regions[1].id'],
    ['区域宽度', (config) => { config.trackpad.regions[0].width = 0.05; }, 'trackpad.regions[0].width'],
    ['区域高度', (config) => { config.trackpad.regions[0].height = 1.2; }, 'trackpad.regions[0].height'],
    ['区域 x', (config) => { config.trackpad.regions[0].x = -0.1; }, 'trackpad.regions[0].x'],
    ['区域 y', (config) => { config.trackpad.regions[0].y = 1.2; }, 'trackpad.regions[0].y'],
    ['区域右越界', (config) => { config.trackpad.regions[0].x = 0.8; }, 'trackpad.regions[0].width'],
    ['区域下越界', (config) => { config.trackpad.regions[0].y = 0.8; }, 'trackpad.regions[0].height'],
  ];
  for (const [name, mutate, expectedPath] of cases) {
    const config = clone(example);
    mutate(config);
    expectPath(await call('soultouch_config_validate', { config }), expectedPath);
    assert.ok(name);
  }

  const overlapped = {
    version: 4,
    trackpad: {
      regions: [
        { id: 'top-left', name: '左上', x: 0, y: 0, width: 0.34, height: 0.5 },
        { id: 'top-right', name: '右上', x: 0.2, y: 0.2, width: 0.34, height: 0.5 },
      ],
    },
    gestures: [
      bindingOf(
        'g',
        triggerOf(1, { type: 'tap', count: 1 }),
        { type: 'shortcut', keys: 'cmd+space' },
      ),
    ],
  };
  const overlapResult = await call('soultouch_config_validate', { config: overlapped });
  expectPath(overlapResult, 'trackpad.regions');
  assert.match(
    overlapResult.errors.find((error) => error.path === 'trackpad.regions').message,
    /重叠/,
  );
});

test('config_validate：阈值范围与压力顺序', async () => {
  const cases = [
    ['tapMaxMs', 700, 'trackpad.thresholds.tapMaxMs'],
    ['multiTapMs', 100, 'trackpad.thresholds.multiTapMs'],
    ['holdMs', 2000, 'trackpad.thresholds.holdMs'],
    ['swipeMillimeters', 2, 'trackpad.thresholds.swipeMillimeters'],
    ['dragMillimeters', 60, 'trackpad.thresholds.dragMillimeters'],
    ['pinchRatio', 0.9, 'trackpad.thresholds.pinchRatio'],
    ['rotateDegrees', 1, 'trackpad.thresholds.rotateDegrees'],
    ['pressureLight', 0.95, 'trackpad.thresholds.pressureLight'],
    ['pressureHard', 0.05, 'trackpad.thresholds.pressureHard'],
    ['palmTravelRatio', 0.95, 'trackpad.thresholds.palmTravelRatio'],
    ['pressureRawMax', 5, 'trackpad.thresholds.pressureRawMax'],
  ];
  for (const [key, value, expectedPath] of cases) {
    const config = clone(example);
    config.trackpad.thresholds[key] = value;
    expectPath(await call('soultouch_config_validate', { config }), expectedPath);
  }

  const reversed = clone(example);
  reversed.trackpad.thresholds.pressureLight = 0.8;
  reversed.trackpad.thresholds.pressureHard = 0.7;
  const order = await call('soultouch_config_validate', { config: reversed });
  expectPath(order, 'trackpad.thresholds.pressureHard');
  assert.match(
    order.errors.find((error) => error.path === 'trackpad.thresholds.pressureHard').message,
    /大于/,
  );
});

test('warnings：4 指垂直与 3 指提示，停用不提示', async () => {
  const vertical = clone(example);
  const verticalResult = await call('soultouch_config_validate', { config: vertical });
  assert.equal(verticalResult.valid, true);
  assert.ok(verticalResult.warnings.some((warning) => warning.includes('Mission Control')));
  assert.ok(verticalResult.warnings.some((warning) => warning.includes('App Exposé')));
  assert.ok(verticalResult.warnings.some((warning) => warning.includes('三指')));

  const disabled = oneGestureConfig(
    bindingOf(
      'v',
      triggerOf(4, { type: 'swipe', direction: 'up' }),
      { type: 'shortcut', keys: 'ctrl+up' },
      false,
    ),
  );
  const disabledResult = await call('soultouch_config_validate', { config: disabled });
  assert.equal(disabledResult.valid, true);
  assert.deepEqual(disabledResult.warnings, []);
});

test('actions：41 个系统动作目录，validator 只认这份目录', async () => {
  assert.equal(ACTIONS.length, 41);
  assert.equal(SYSTEM_ACTION_IDS.length, 41);
  assert.deepEqual(SYSTEM_ACTION_IDS, ACTIONS.map((action) => action.id));
  assert.equal(new Set(SYSTEM_ACTION_IDS).size, 41);

  const categories = ['window', 'system', 'edit', 'media', 'input', 'app'];
  const kinds = ['shortcut', 'media', 'app', 'run'];
  for (const action of ACTIONS) {
    assert.deepEqual(
      Object.keys(action).sort(),
      ['category', 'detail', 'id', 'kind', 'label'].sort(),
      action.id,
    );
    assert.ok(typeof action.label === 'string' && action.label.trim() !== '', action.id);
    assert.ok(categories.includes(action.category), action.id);
    assert.ok(kinds.includes(action.kind), action.id);
    assert.ok(typeof action.detail === 'string' && action.detail.trim() !== '', action.id);
  }

  const byId = new Map(ACTIONS.map((action) => [action.id, action]));
  assert.equal(byId.get('missionControl').label, '调度中心');
  assert.equal(byId.get('missionControl').detail, 'ctrl+up');
  assert.equal(byId.get('screenshotArea').kind, 'run');
  assert.equal(byId.get('screenshotArea').detail, 'screencapture -i -c');
  assert.equal(byId.get('finder').kind, 'app');
  assert.equal(byId.get('finder').detail, 'com.apple.finder');
  assert.equal(byId.get('playPause').kind, 'media');
  assert.equal(byId.get('vscode').detail, 'com.microsoft.VSCode');

  for (const id of SYSTEM_ACTION_IDS) {
    const result = validateConfig(
      oneGestureConfig(
        bindingOf(
          'g',
          triggerOf(4, { type: 'swipe', axis: 'horizontal' }),
          { type: 'system', name: id },
        ),
      ),
    );
    assert.equal(result.valid, true, `${id}: ${JSON.stringify(result.errors)}`);
  }

  const unknown = validateConfig(
    oneGestureConfig(
      bindingOf(
        'g',
        triggerOf(4, { type: 'swipe', axis: 'horizontal' }),
        { type: 'system', name: 'notAnAction' },
      ),
    ),
  );
  assert.equal(unknown.valid, false);
  assert.ok(unknown.errors.some((error) => error.path === 'gestures[0].action.name'));
});

test('presets：至少 8 条 v4 绑定，组合后能通过校验', () => {
  assert.ok(PRESETS.length >= 8);
  assert.deepEqual(
    PRESETS.map((preset) => preset.id),
    [
      'window-switcher',
      'mission-control',
      'app-expose',
      'show-desktop',
      'tab-next',
      'tab-prev',
      'corner-screenshot',
      'media-corner',
    ],
  );
  for (const preset of PRESETS) {
    assert.deepEqual(Object.keys(preset).sort(), ['action', 'id', 'trigger']);
    assert.ok(preset.trigger?.operations?.length);
    assert.ok(preset.action && preset.action.type);
  }

  const combined = {
    version: 4,
    gestures: PRESETS.map((preset) => ({ ...clone(preset), enabled: true })),
  };
  const result = validateConfig(combined);
  assert.equal(result.valid, true, JSON.stringify(result.errors));
  assert.equal(result.normalized.gestures.length, PRESETS.length);
});

test('config_set：首次写入无备份，权限 0600，内容归一化', async () => {
  const result = await call('soultouch_config_set', { config: example });
  assert.equal(result.saved, true);
  assert.equal(result.path, configPath);
  assert.equal(result.backup, null);
  assert.equal(result.dryRun, false);
  assert.deepEqual(result.normalized, example);
  assert.equal(fs.statSync(configPath).mode & 0o777, 0o600);
  assert.deepEqual(readWritten(), example);
});

test('config_set：raw 文本、备份 0600、dryRun 不写', async () => {
  const rawResult = await call('soultouch_config_set', { raw: JSON.stringify(example, null, 2) });
  assert.equal(rawResult.saved, true);
  assert.ok(rawResult.backup && fs.existsSync(rawResult.backup));
  assert.equal(fs.statSync(rawResult.backup).mode & 0o777, 0o600);

  const before = fs.readFileSync(configPath, 'utf8');
  const backupCount = listBackups().length;
  const modified = clone(example);
  modified.switcher.stepMillimeters = 20;
  const dry = await call('soultouch_config_set', { config: modified, dryRun: true });
  assert.equal(dry.saved, false);
  assert.equal(dry.dryRun, true);
  assert.equal(dry.backup, null);
  assert.equal(dry.normalized.switcher.stepMillimeters, 20);
  assert.equal(fs.readFileSync(configPath, 'utf8'), before);
  assert.equal(listBackups().length, backupCount);
});

test('config_set/reset：配置锁忙时保留原文件和备份', { skip: process.platform !== 'darwin' }, async () => {
  const original = fs.readFileSync(configPath);
  const previousBackups = listBackups();
  const lock = spawn('/usr/bin/lockf', [
    '-k', '-t', '0', `${configPath}.lock`,
    process.execPath, '-e', 'console.log("locked"); process.stdin.resume()',
  ], { stdio: ['pipe', 'pipe', 'ignore'] });
  const closed = once(lock, 'close');
  try {
    await Promise.race([
      once(lock.stdout, 'data'),
      closed.then(([code]) => { throw new Error(`取得测试配置锁失败：${code}`); }),
    ]);
    await assert.rejects(() => call('soultouch_config_set', { config: example }), /另一处正在保存配置/);
    await assert.rejects(() => call('soultouch_config_reset'), /另一处正在保存配置/);
    assert.deepEqual(fs.readFileSync(configPath), original);
    assert.deepEqual(listBackups(), previousBackups);
  } finally {
    lock.stdin.end();
    await closed;
  }
});

test('config_set：坏配置、双输入、缺输入与超大配置都明确拒绝', async () => {
  const before = fs.readFileSync(configPath, 'utf8');
  const backupCount = listBackups().length;

  const bad = clone(example);
  bad.gestures[0].trigger.fingers = 0;
  await assert.rejects(() => call('soultouch_config_set', { config: bad }), /配置校验失败/);
  assert.equal(fs.readFileSync(configPath, 'utf8'), before);
  assert.equal(listBackups().length, backupCount);

  await assert.rejects(() => call('soultouch_config_set', { config: example, raw: '{}' }), /只能提供一个/);
  await assert.rejects(() => call('soultouch_config_set', {}), /必须提供/);
  await assert.rejects(() => call('soultouch_config_set', { raw: '{oops' }), /配置校验失败/);

  const huge = clone(example);
  huge.gestures[0].action = { type: 'url', url: 'https://example.com/' + 'a'.repeat(70000) };
  await assert.rejects(() => call('soultouch_config_set', { config: huge }), /64KB|超过/);
  assert.equal(fs.readFileSync(configPath, 'utf8'), before);
});

test('备份保留最近 10 份，全部 0600', async () => {
  for (let index = 0; index < 12; index += 1) {
    const config = clone(example);
    config.switcher.stepMillimeters = 5 + (index % 21);
    await call('soultouch_config_set', { config });
  }
  const backups = listBackups();
  assert.equal(backups.length, 10);
  for (const name of backups) {
    assert.equal(fs.statSync(path.join(backupDir, name)).mode & 0o777, 0o600);
  }
});

test('config_reset：先备份再恢复模板，dryRun 不写', async () => {
  const modified = clone(example);
  modified.switcher.maxCards = 7;
  await call('soultouch_config_set', { config: modified });

  const before = fs.readFileSync(configPath, 'utf8');
  const dry = await call('soultouch_config_reset', { dryRun: true });
  assert.equal(dry.saved, false);
  assert.equal(dry.dryRun, true);
  assert.equal(fs.readFileSync(configPath, 'utf8'), before);

  const result = await call('soultouch_config_reset');
  assert.equal(result.saved, true);
  assert.ok(result.backup && fs.existsSync(result.backup));
  assert.deepEqual(readWritten(), example);
  assert.deepEqual(result.normalized, example);
});

test('路径不越界：工具忽略调用方传入的 path', async () => {
  const evil = path.join(tmp, 'evil.json');
  const got = await call('soultouch_config_get', { path: evil });
  assert.equal(got.path, configPath);

  const saved = await call('soultouch_config_set', { config: example, path: evil });
  assert.equal(saved.path, configPath);
  assert.equal(fs.existsSync(evil), false);
  assert.equal(path.dirname(resolvePaths().configFile), tmp);
});

test('status：没有 runtime 时 running:false，不报错', async () => {
  const result = await call('soultouch_status');
  assert.equal(result.config.path, configPath);
  assert.equal(result.config.exists, true);
  assert.equal(result.config.valid, true);
  assert.equal(result.app.running, false);
  assert.equal(result.app.runtimeExists, false);
  assert.equal(result.permissions.source, 'unknown');
  assert.equal(result.permissions.accessibility, 'unknown');
  for (const key of REPORT_KEYS) {
    assert.ok(key in result.conflicts, `conflicts 缺少报告字段 ${key}`);
  }
  assert.equal(typeof result.conflicts.available, 'boolean');
  assert.equal(result.conflicts.settings.length, 15);
  // 每条设置无论解释成 on/off/unknown 都必须带齐字段，否则 MCP 与面板结构会漂移。
  for (const item of result.conflicts.settings) {
    for (const key of ['id', 'name', 'key', 'domains', 'evidence', 'state', 'verified', 'rawValues', 'notes']) {
      assert.ok(key in item, `settings.${item.id} 缺少字段 ${key}`);
    }
    assert.ok(Array.isArray(item.domains) && item.domains.length > 0);
    assert.equal(typeof item.evidence, 'string');
    assert.ok(['on', 'off', 'unknown'].includes(item.state));
  }
  assert.ok(Array.isArray(result.conflicts.assessments));
  assert.ok(Array.isArray(result.conflicts.blockedBindingIds));
  assert.ok(Array.isArray(result.conflicts.riskCoverage) && result.conflicts.riskCoverage.length > 0);
  assert.deepEqual(result.runtimeEffective, {
    available: false,
    note: 'App 未运行或尚未写入系统手势快照',
  });
  assert.equal(typeof result.checkedAt, 'string');
});

test('status：runtime pid 回查，拒绝陈旧 pid 与坏 JSON', async () => {
  fs.writeFileSync(
    runtimePath,
    JSON.stringify({
      pid: process.pid,
      permissions: { accessibility: true, screenRecording: 'denied' },
      lastError: 'boom',
    }),
  );
  const live = await call('soultouch_status');
  assert.equal(live.app.running, true);
  assert.equal(live.app.pid, process.pid);
  assert.equal(live.permissions.accessibility, true);
  assert.equal(live.permissions.screenRecording, false);
  assert.equal(live.permissions.source, 'runtime');
  assert.equal(live.lastError, 'boom');

  fs.writeFileSync(runtimePath, JSON.stringify({ pid: 99999999, permissions: {} }));
  const stale = await call('soultouch_status');
  assert.equal(stale.app.running, false);
  assert.equal(stale.app.stale, true);

  fs.writeFileSync(runtimePath, '{bad');
  const broken = await call('soultouch_status');
  assert.equal(broken.app.running, false);
  assert.match(broken.app.error, /JSON/);
});

test('doctor：只读体检返回检查项与进程扫描', async () => {
  // 固定 runtime 为「App 在跑、但没写 systemConflicts」，让 runtimeEffective 判定不依赖上一条用例。
  fs.writeFileSync(runtimePath, JSON.stringify({ pid: process.pid, permissions: {} }));
  const result = await call('soultouch_doctor');
  assert.equal(result.config.path, configPath);
  assert.equal(result.config.writable.ok, true);
  assert.ok(Array.isArray(result.checks) && result.checks.length >= 6);
  assert.equal(typeof result.app.built, 'boolean');
  assert.ok(Array.isArray(result.gestureTools.detected));
  for (const key of REPORT_KEYS) {
    assert.ok(key in result.conflicts, `doctor.conflicts 缺少报告字段 ${key}`);
  }
  assert.equal(typeof result.conflicts.available, 'boolean');
  const systemGestures = result.checks.find((check) => check.id === 'system-gestures');
  assert.ok(systemGestures, '缺少 system-gestures 检查项');
  assert.ok(['ok', 'warn'].includes(systemGestures.status));
  assert.deepEqual(result.runtimeEffective, {
    available: false,
    note: 'App 未运行或尚未写入系统手势快照',
  });
  assert.equal(typeof result.checkedAt, 'string');
});

test('conflicts：夹具经 evaluateSystemConflicts 结论与 expected 一致（至少 2 份）', () => {
  const fixtureDir = path.join(root, 'lib', 'fixtures', 'system-conflicts');
  const names = fs
    .readdirSync(fixtureDir)
    .filter((name) => name.endsWith('.json'))
    .sort();
  assert.ok(names.length >= 2, `夹具不足 2 份：${names.length}`);
  let checked = 0;
  for (const name of names) {
    const fixture = JSON.parse(fs.readFileSync(path.join(fixtureDir, name), 'utf8'));
    const report = evaluateSystemConflicts(fixture.bindings, fixture.snapshot, fixture.policy);
    assert.equal(report.assessments.length, fixture.bindings.length, name);
    for (const [bindingId, expected] of Object.entries(fixture.expected)) {
      const assessment = report.assessments.find((item) => item.bindingId === bindingId);
      assert.ok(assessment, `${name}/${bindingId} 缺少评估`);
      assert.equal(assessment.verdict, expected.verdict, `${name}/${bindingId} verdict`);
      assert.equal(assessment.blocked, expected.blocked, `${name}/${bindingId} blocked`);
      assert.equal(
        assessment.effectiveEnabled,
        !expected.blocked && assessment.configuredEnabled,
        `${name}/${bindingId} effectiveEnabled`,
      );
      assert.ok(assessment.reasons.length > 0, `${name}/${bindingId} reasons 不能为空`);
      checked += 1;
    }
  }
  assert.ok(checked >= 2, `只核对了 ${checked} 条 binding`);
});

test('runtimeEffective：读 App 写入的 systemConflicts，缺字段不伪造', async () => {
  const report = evaluateSystemConflicts(
    [
      bindingOf(
        'g',
        triggerOf(3, { type: 'tap' }),
        { type: 'shortcut', keys: 'cmd+space' },
      ),
    ],
    {
      generation: 2,
      capturedAt: '2026-11-18T15:00:00.000Z',
      fresh: true,
      durationMilliseconds: 5,
      domains: {},
      notes: [],
    },
    'systemFirst',
  );
  const scrollGuard = { configured: true, installed: true, active: false };
  fs.writeFileSync(
    runtimePath,
    JSON.stringify({
      pid: process.pid,
      systemConflicts: { report, scrollGuard, appRunning: true },
    }),
  );
  const status = await call('soultouch_status');
  assert.equal(status.runtimeEffective.available, true);
  assert.equal(status.runtimeEffective.note, null);
  assert.equal(status.runtimeEffective.report.snapshotGeneration, 2);
  assert.deepEqual(status.runtimeEffective.scrollGuard, scrollGuard);
  assert.equal(status.runtimeEffective.appRunning, true);

  // scrollGuard 缺字段：整份快照不可信，明确 available:false，绝不补 false。
  fs.writeFileSync(
    runtimePath,
    JSON.stringify({
      pid: process.pid,
      systemConflicts: { report, scrollGuard: { configured: true }, appRunning: true },
    }),
  );
  const partial = await call('soultouch_status');
  assert.deepEqual(partial.runtimeEffective, {
    available: false,
    note: 'App 未运行或尚未写入系统手势快照',
  });
  assert.equal('scrollGuard' in partial.runtimeEffective, false);

  // 陈旧 pid：即使文件里有 systemConflicts，也不能当成 App 实际生效。
  fs.writeFileSync(
    runtimePath,
    JSON.stringify({
      pid: 99999999,
      systemConflicts: { report, scrollGuard, appRunning: true },
    }),
  );
  const stale = await call('soultouch_status');
  assert.deepEqual(stale.runtimeEffective, {
    available: false,
    note: 'App 未运行或尚未写入系统手势快照',
  });
});

test('操作序列：前轻后重、八向与长滑动可保存，重复与交叉歧义拒绝', async () => {
  const a = bindingOf('sequence', triggerOf(4, {type:'tap', count:3}, {press:'light'}), {type:'system', name:'copy'});
  a.trigger.operations[2] = {press:'any', systemPress:'hard', long:true, swipe:true, directions:['upRight','right']};
  const config = oneGestureConfig(a);
  assert.equal((await call('soultouch_config_validate', {config})).valid, true);
  const result = await call('soultouch_config_set', {config});
  assert.equal(result.saved, true);
  assert.deepEqual(readWritten().gestures[0].trigger.operations, a.trigger.operations);
  const duplicate = clone(a); duplicate.id='duplicate'; duplicate.trigger.operations[2].directions.reverse();
  expectPath(validateConfig({...config, gestures:[a, duplicate]}), 'gestures');
  const raw = bindingOf('raw', triggerOf(4,{type:'tap'}, {press:'hard'}), {type:'system',name:'copy'});
  const system = bindingOf('system',triggerOf(4,{type:'tap'}, {systemPress:'hard'}), {type:'system',name:'paste'});
  expectPath(validateConfig(oneGestureConfig(raw, {gestures:[raw,system]})), 'gestures');
});

test('操作序列：不合法条件明确拒绝，旧格式不自动迁移', () => {
  for (const version of [1,2,3,5]) assert.equal(validateConfig({...clone(example),version}).valid,false);
  const mutations = [
    c => { c.gestures[1].trigger.operations=[]; },
    c => { c.gestures[1].trigger.operations[0].directions=[]; },
    c => { c.gestures[1].trigger.operations[0].directions=['right','right']; },
    c => { c.gestures[1].trigger.operations[0].directions=['invalid']; },
    c => { c.gestures[1].trigger.operations[0].systemPress='invalid'; },
    c => { c.gestures[1].trigger.operations[0].long='yes'; },
    c => { c.gestures[0].trigger.operations[0].long=true; },
    c => { c.gestures[0].trigger.operations[0].directions=['left']; },
  ];
  for(const mutate of mutations){const c=clone(example);mutate(c);assert.equal(validateConfig(c).valid,false);}
});

test('v4 schema 和预设均采用操作序列，不含旧形态字段', () => {
  const schema=JSON.parse(fs.readFileSync(path.join(root,'config.schema.json'),'utf8'));
  assert.equal(schema.properties.version.const,4);
  assert.equal(schema.definitions.operation.properties.directions.items.enum.length,8);
  assert.equal(schema.definitions.trigger.properties.pattern,undefined);
  assert.deepEqual(schema.definitions.operation.required, ['press','systemPress','long','swipe','directions']);
  assert.equal(VERSION,4);
});
