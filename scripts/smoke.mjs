#!/usr/bin/env node
/**
 * soul-touch 的 CI / 本地冒烟：构建、单测、状态机自检、示例配置与 MCP 回归。
 *
 * 只跑非 GUI 路径：不打开面板、不请求 TCC、不激活窗口。
 * 非 macOS 直接跳过（exit 0）。
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '..');

if (process.platform !== 'darwin') {
  console.log('[smoke] 当前平台不是 macOS，跳过 soul-touch 冒烟。');
  process.exit(0);
}

function run(label, command, args, timeout = 900_000) {
  const started = Date.now();
  const result = spawnSync(command, args, {
    cwd: root,
    env: process.env,
    encoding: 'utf8',
    timeout,
  });

  if (result.error || result.status !== 0) {
    const status = result.status === null ? 'spawn error' : `exit ${result.status}`;
    process.stderr.write(`\n[smoke] ${label} 失败（${status}）\n`);
    if (result.error) process.stderr.write(`${result.error.message}\n`);
    if (result.stdout) process.stderr.write(result.stdout);
    if (result.stderr) process.stderr.write(result.stderr);
    process.exit(1);
  }

  console.log(`[smoke] ${label} ok (${((Date.now() - started) / 1000).toFixed(1)}s)`);
  return result;
}

function binaryPath() {
  const preferred = path.join(root, '.build', 'debug', 'SoulTouch');
  if (fs.existsSync(preferred)) return preferred;

  const result = spawnSync('swift', ['build', '--show-bin-path'], {
    cwd: root,
    encoding: 'utf8',
  });
  if (result.status !== 0) {
    process.stderr.write(result.stderr || '无法定位 Swift 构建产物目录\n');
    process.exit(1);
  }
  return path.join(result.stdout.trim(), 'SoulTouch');
}

console.log('[smoke] soul-touch');

run('swift build', 'swift', ['build']);
run('swift test', 'swift', ['test']);

const binary = binaryPath();
if (!fs.existsSync(binary)) {
  console.error(`[smoke] 找不到 SoulTouch 可执行文件：${binary}`);
  process.exit(1);
}

const selftestResult = run('selftest --json', binary, ['selftest', '--json']);
const selftest = JSON.parse(selftestResult.stdout);
if (selftest.failed !== 0) {
  console.error(`[smoke] selftest 失败：${selftest.failed} 项`);
  process.exit(1);
}
console.log(`[smoke] selftest passed=${selftest.passed} failed=${selftest.failed}`);

// 系统手势设置快照 CLI：保存基线后立刻比对必须没有变化；JSON 只输出白名单项。
const prefsDir = path.join(root, 'build');
fs.mkdirSync(prefsDir, { recursive: true });
const prefsBaseline = path.join(prefsDir, 'prefs-smoke.json');
run('preferences --save', binary, ['preferences', '--save', prefsBaseline]);
const prefsDiff = run('preferences --diff', binary, ['preferences', '--diff', prefsBaseline]);
if (!prefsDiff.stdout.includes('没有变化')) {
  console.error('[smoke] preferences --diff 对刚保存的基线报告了变化');
  process.exit(1);
}
const prefsJSON = JSON.parse(
  run('preferences --json', binary, ['preferences', '--json']).stdout,
);
const prefsStates = new Set(['on', 'off', 'unknown']);
if (!Array.isArray(prefsJSON.settings) || prefsJSON.settings.length !== 15) {
  console.error(
    `[smoke] preferences --json 应输出 15 项白名单设置，实际 ${prefsJSON.settings?.length}`,
  );
  process.exit(1);
}
for (const item of prefsJSON.settings) {
  if (!prefsStates.has(item.state)) {
    console.error(`[smoke] ${item.id} 的状态非法：${item.state}`);
    process.exit(1);
  }
}
if (!prefsJSON.settings.every((item) => item.key && item.id)) {
  console.error('[smoke] preferences --json 缺少 id/key');
  process.exit(1);
}

// 系统动作目录必须与 JS 镜像一致，否则调用方会显示不存在的动作 id。
const actionsResult = run('actions --json', binary, ['actions', '--json']);
const swiftActionIDs = JSON.parse(actionsResult.stdout).actions.map((action) => action.id);
const { ACTIONS } = await import(path.join(root, 'lib', 'actions.mjs'));
const pageActionIDs = ACTIONS.map((action) => action.id);
if (JSON.stringify(swiftActionIDs) !== JSON.stringify(pageActionIDs)) {
  console.error('[smoke] 系统动作目录与 lib/actions.mjs 不一致');
  console.error('  swift:', swiftActionIDs.join(','));
  console.error('  page :', pageActionIDs.join(','));
  process.exit(1);
}
console.log(`[smoke] actions ${swiftActionIDs.length} 个，与 lib/actions.mjs 一致`);

// Swift 校验器与 MCP 用的 JS 镜像必须有相同的判定：否则调用方显示「已保存」，
// App 热加载却拒绝这份配置。这里对一组边界输入比对 valid 与第一条错误 path。
const { validateConfig } = await import(path.join(root, 'lib', 'validator.mjs'));
const parityCases = [
  ['old-format', config => { config.version = 3; }],
  ['system-press', config => { config.gestures[3].trigger.operations[0].systemPress = 'hard'; }],
  ['bad-system-press', config => { config.gestures[3].trigger.operations[0].systemPress = 'invalid'; }],
  ['empty-operations', config => { config.gestures[1].trigger.operations = []; }],
  ['swipe-no-direction', config => { config.gestures[1].trigger.operations[0].directions = []; }],
  ['stationary-direction', config => { config.gestures[3].trigger.operations[0].directions = ['right']; }],
  ['long-swipe', config => { config.gestures[1].trigger.operations[0].long = true; }],
  ['diagonal', config => { config.gestures[1].trigger.operations[0].directions = ['upRight']; }],
  ['directions-duplicate', config => { config.gestures[1].trigger.operations[0].directions = ['up', 'up']; }],
  ['null-operation-field', config => { config.gestures[1].trigger.operations[0].long = null; }],
  ['unknown-operation-field', config => { config.gestures[1].trigger.operations[0].afterHold = true; }],
  ['unknown-trigger-field', config => { config.gestures[1].trigger.pattern = {type:'hold'}; }],
  ['prefix-can-not-swipe', config => { const t=config.gestures[1].trigger; t.operations.push(structuredClone(t.operations[0])); }],
  ['mixed-prefixes', config => { const t=config.gestures[3].trigger; t.operations=[structuredClone(t.operations[0]),{...t.operations[0],press:'light'},structuredClone(t.operations[0])]; }],
  ['ambiguous-pressure', config => {
      const a=structuredClone(config.gestures[3]), b=structuredClone(a);a.id='raw';b.id='system';
      a.trigger.operations[0].press='hard';b.trigger.operations[0].press='any';b.trigger.operations[0].systemPress='hard';config.gestures=[a,b];
  }],
  ['strict-subset', config => {
      const a=structuredClone(config.gestures[3]), b=structuredClone(a);a.id='any';b.id='hard';
      a.trigger.operations[0].press='any';b.trigger.operations[0].press='hard';config.gestures=[a,b];
  }],
  ['valid', (config) => config],
  ['switcher-columns-low', (config) => { config.switcher.columns = 0; }],
  ['switcher-columns-high', (config) => { config.switcher.columns = 13; }],
  ['switcher-columns-max', (config) => { config.switcher.columns = 12; }],
  ['switcher-rows-low', (config) => { config.switcher.rows = 0; }],
  ['switcher-rows-high', (config) => { config.switcher.rows = 9; }],
  ['switcher-rows-max', (config) => { config.switcher.rows = 8; }],
  ['switcher-one-cell', (config) => {
    config.switcher.columns = 1;
    config.switcher.rows = 1;
  }],
  ['switcher-defaults', (config) => {
    delete config.switcher.columns;
    delete config.switcher.rows;
  }],
  ['switcher-card-size', (config) => { config.switcher.cardSize = 'huge'; }],
  ['switcher-card-large', (config) => { config.switcher.cardSize = 'large'; }],
  ['blank-region-name', (config) => { config.trackpad.regions[0].name = ''; }],
  ['float-threshold', (config) => { config.trackpad.thresholds.multiTapMs = 300.5; }],
  ['trackpad-size', (config) => { config.trackpad.sizeMillimeters.width = 10; }],
  ['reserved-region-id', (config) => { config.trackpad.regions[0].id = 'any'; }],
  ['finger-range', (config) => { config.gestures[0].trigger.fingers = 0; }],
  ['region-overlap', (config) => {
    config.trackpad.regions[1] = {
      ...config.trackpad.regions[1],
      x: config.trackpad.regions[0].x + 0.01,
      y: config.trackpad.regions[0].y + 0.01,
    };
  }],
  ['tiny-overlap-ok', (config) => {
    config.trackpad.regions[1] = {
      ...config.trackpad.regions[1],
      x: config.trackpad.regions[0].x + config.trackpad.regions[0].width - 0.0005,
      y: config.trackpad.regions[0].y + config.trackpad.regions[0].height - 0.0005,
    };
  }],
  ['small-overlap-bad', (config) => {
    config.trackpad.regions[1] = {
      ...config.trackpad.regions[1],
      x: config.trackpad.regions[0].x + config.trackpad.regions[0].width - 0.0015,
      y: config.trackpad.regions[0].y + config.trackpad.regions[0].height - 0.0015,
    };
  }],
  ['pressure-order', (config) => { config.trackpad.thresholds.pressureHard = 0.2; }],
  ['switcher-position', (config) => { config.switcher.position = 'left'; }],
  ['unknown-system', (config) => { config.gestures[0].action = { type: 'system', name: 'nope' }; }],
  ['duplicate-trigger', (config) => {
    config.gestures[1] = { ...config.gestures[0], id: 'duplicate' };
  }],
];
const parityExample = JSON.parse(
  fs.readFileSync(path.join(root, 'config.example.json'), 'utf8'),
);
for (const [name, mutate] of parityCases) {
  const config = JSON.parse(JSON.stringify(parityExample));
  mutate(config);
  const file = path.join(os.tmpdir(), `soultouch-parity-${process.pid}-${name}.json`);
  fs.writeFileSync(file, JSON.stringify(config));
  try {
    const result = run(`validate ${name}`, binary, ['validate', '--json', file]);
    const swift = JSON.parse(result.stdout);
    const js = validateConfig(config);
    const swiftPath = swift.valid ? '' : (swift.errors[0] && swift.errors[0].path) || '';
    const jsPath = js.valid ? '' : (js.errors[0] && js.errors[0].path) || '';
    // 只比接受/拒绝：Codable 的整型字段遇到小数会在解码层整体失败，
    // Swift 拿不到字段 path，而 JS 能定位到字段；两边都不接受就够了。
    if (swift.valid !== js.valid) {
      console.error(`[smoke] Swift/JS 校验不一致：${name}`);
      console.error(`  swift: valid=${swift.valid} path=${swiftPath}`);
      console.error(`  js   : valid=${js.valid} path=${jsPath}`);
      process.exit(1);
    }
  } finally {
    fs.unlinkSync(file);
  }
}
console.log(`[smoke] validate parity ${parityCases.length} 个用例，Swift 与 lib/validator.mjs 一致`);

const examplePath = path.join(root, 'config.example.json');
const example = JSON.parse(fs.readFileSync(examplePath, 'utf8'));
if (
  example.version !== 4
  || !Array.isArray(example.gestures)
  || example.gestures.length === 0
  || !example.gestures.every((binding) => binding && binding.trigger && binding.action)
) {
  console.error('[smoke] config.example.json 结构不符合预期');
  process.exit(1);
}
// 默认九宫格是 Swift / 示例配置 / JS 校验三处共用的约定；漂移会让 MCP 和面板算出不同区域。
const { DEFAULT_TRACKPAD } = await import(path.join(root, 'lib', 'validator.mjs'));
const exampleRegions = example.trackpad.regions;
const jsRegions = DEFAULT_TRACKPAD.regions;
const sameRegion = (a, b) =>
  a.id === b.id
  && Math.abs(a.x - b.x) < 1e-9
  && Math.abs(a.y - b.y) < 1e-9
  && Math.abs(a.width - b.width) < 1e-9
  && Math.abs(a.height - b.height) < 1e-9;
if (
  exampleRegions.length !== jsRegions.length
  || !exampleRegions.every((region, index) => sameRegion(region, jsRegions[index]))
) {
  console.error('[smoke] config.example.json 的默认区域与 lib/validator.mjs 不一致');
  process.exit(1);
}
console.log(`[smoke] config.example.json ok（默认 ${exampleRegions.length} 区，与 lib/validator.mjs 一致；完整解码由 swift test 覆盖）`);

// 备份契约与 Swift 的 ConfigStoreTests 对齐：命名格式、0600 权限、只留最近 10 份。
// App 内是 Swift，MCP 侧是 lib/config.mjs，两份实现必须产出同一组可核对的事实。
const { saveConfig, listBackups, MAX_BACKUPS } = await import(path.join(root, 'lib', 'config.mjs'));
const backupRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'soultouch-backup-'));
try {
  const paths = {
    configFile: path.join(backupRoot, 'config.json'),
    backupDir: path.join(backupRoot, 'backups'),
  };
  // 备份目录已存在且权限更宽时，保存也要收紧到 0700（与 Swift 每次 chmod 一致）。
  fs.mkdirSync(paths.backupDir, { recursive: true });
  fs.chmodSync(paths.backupDir, 0o755);
  fs.writeFileSync(paths.configFile, JSON.stringify(example));
  for (let index = 0; index < MAX_BACKUPS + 2; index += 1) {
    const config = structuredClone(example);
    config.switcher.stepMillimeters = 5 + index;
    saveConfig(paths, config);
  }

  const names = fs.readdirSync(paths.backupDir).sort();
  const namePattern = /^config\.\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z(?:-\d+)?\.json$/;
  if (names.length !== MAX_BACKUPS) {
    console.error(`[smoke] 备份数量应为 ${MAX_BACKUPS}，实际 ${names.length}`);
    process.exit(1);
  }
  for (const name of names) {
    if (!namePattern.test(name)) {
      console.error(`[smoke] 备份命名不符合契约：${name}`);
      process.exit(1);
    }
    const mode = fs.statSync(path.join(paths.backupDir, name)).mode & 0o777;
    if (mode !== 0o600) {
      console.error(`[smoke] 备份权限应为 0600，实际 ${mode.toString(8)}：${name}`);
      process.exit(1);
    }
  }
  const dirMode = fs.statSync(paths.backupDir).mode & 0o777;
  if (dirMode !== 0o700) {
    console.error(`[smoke] 备份目录权限应为 0700，实际 ${dirMode.toString(8)}`);
    process.exit(1);
  }
  const steps = names
    .map((name) => JSON.parse(
      fs.readFileSync(path.join(paths.backupDir, name), 'utf8'),
    ).switcher.stepMillimeters)
    .sort((a, b) => a - b);
  const expected = Array.from({ length: MAX_BACKUPS }, (_, index) => 6 + index);
  if (JSON.stringify(steps) !== JSON.stringify(expected)) {
    console.error(`[smoke] 保留的备份内容不对：${steps.join(',')}`);
    process.exit(1);
  }
  // 同一毫秒内的 -2/-10 后缀必须排在 base 之后；裁剪顺序依赖这个键。
  const orderDir = path.join(backupRoot, 'order');
  fs.mkdirSync(orderDir, { recursive: true });
  const base = 'config.2026-01-02T03-04-05-006Z.json';
  const second = 'config.2026-01-02T03-04-05-006Z-2.json';
  const tenth = 'config.2026-01-02T03-04-05-006Z-10.json';
  for (const name of [tenth, base, second]) {
    fs.writeFileSync(path.join(orderDir, name), '{}');
  }
  const listed = listBackups({ backupDir: orderDir }).map((file) => path.basename(file));
  if (JSON.stringify(listed) !== JSON.stringify([base, second, tenth])) {
    console.error(`[smoke] 备份排序不对：${listed.join(',')}`);
    process.exit(1);
  }
  console.log(`[smoke] backup 契约 ${MAX_BACKUPS} 份，命名/权限/裁剪与 Swift 侧一致`);
} finally {
  fs.rmSync(backupRoot, { recursive: true, force: true });
}

// 系统手势冲突：夹具是 Swift 与 JS 的共享事实来源，两边必须给出同一结论。
const { evaluateSystemConflicts } = await import(path.join(root, 'lib', 'conflicts.mjs'));
const fixtureDir = path.join(root, 'lib', 'fixtures', 'system-conflicts');
const fixtureNames = fs
  .readdirSync(fixtureDir)
  .filter((name) => name.endsWith('.json'))
  .sort();
if (fixtureNames.length === 0) {
  console.error(`[smoke] 系统手势冲突夹具目录为空：${fixtureDir}`);
  process.exit(1);
}
for (const name of fixtureNames) {
  const fixture = JSON.parse(fs.readFileSync(path.join(fixtureDir, name), 'utf8'));
  const report = evaluateSystemConflicts(fixture.bindings, fixture.snapshot, fixture.policy);
  const fail = (bindingId, detail) => {
    console.error(`[smoke] 夹具不一致：${name} / ${bindingId}：${detail}`);
    process.exit(1);
  };
  for (const [bindingId, expected] of Object.entries(fixture.expected)) {
    const assessment = report.assessments.find((item) => item.bindingId === bindingId);
    if (!assessment) fail(bindingId, '报告里缺少这条绑定的评估');
    if (assessment.verdict !== expected.verdict) {
      fail(bindingId, `verdict=${assessment.verdict}，期望 ${expected.verdict}`);
    }
    if (assessment.blocked !== expected.blocked) {
      fail(bindingId, `blocked=${assessment.blocked}，期望 ${expected.blocked}`);
    }
    const effectiveEnabled = !expected.blocked && assessment.configuredEnabled;
    if (assessment.effectiveEnabled !== effectiveEnabled) {
      fail(
        bindingId,
        `effectiveEnabled=${assessment.effectiveEnabled}，期望 ${effectiveEnabled}`,
      );
    }
    if (assessment.reasons.length === 0) fail(bindingId, 'reasons 不能为空');
  }
  const expectedBlocked = Object.entries(fixture.expected)
    .filter(([, expected]) => expected.blocked)
    .map(([bindingId]) => bindingId)
    .sort();
  const actualBlocked = [...report.blockedBindingIds].sort();
  if (JSON.stringify(actualBlocked) !== JSON.stringify(expectedBlocked)) {
    fail('(blockedBindingIds)', `${actualBlocked.join(',') || '空'}，期望 ${expectedBlocked.join(',') || '空'}`);
  }
}
console.log(`[smoke] 系统手势冲突夹具 ${fixtureNames.length} 份，JS 结论与 expected 一致`);

// 两个新默认值必须与 lib/validator.mjs 的默认引擎一致，否则面板与 MCP 会显示不同策略。
const { normalizeConfig } = await import(path.join(root, 'lib', 'validator.mjs'));
const validatorEngine = normalizeConfig({ version: 4, gestures: [] }).value.engine;
if (example.engine.blockScrollWhileSwiping !== false) {
  console.error(
    `[smoke] config.example.json 的 engine.blockScrollWhileSwiping 应为 false，实际 ${example.engine.blockScrollWhileSwiping}`,
  );
  process.exit(1);
}
if (example.engine.systemConflictPolicy !== 'systemFirst') {
  console.error(
    `[smoke] config.example.json 的 engine.systemConflictPolicy 应为 systemFirst，实际 ${example.engine.systemConflictPolicy}`,
  );
  process.exit(1);
}
if (
  validatorEngine.blockScrollWhileSwiping !== example.engine.blockScrollWhileSwiping
  || validatorEngine.systemConflictPolicy !== example.engine.systemConflictPolicy
) {
  console.error('[smoke] config.example.json 的引擎默认值与 lib/validator.mjs 不一致');
  console.error(`  example : ${JSON.stringify(example.engine)}`);
  console.error(`  validator: ${JSON.stringify(validatorEngine)}`);
  process.exit(1);
}
console.log('[smoke] systemConflictPolicy / blockScrollWhileSwiping 默认值与 lib/validator.mjs 一致');

run('mcp-smoke', process.execPath, ['--test', 'scripts/mcp-smoke.mjs']);

console.log('[smoke] 全部通过');
