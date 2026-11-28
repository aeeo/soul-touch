#!/usr/bin/env node
/**
 * SoulTouch 卸载脚本：按固定顺序退出进程、注销登录项、重置 TCC、
 * 注销 LaunchServices、删除 App，最后处理支持目录。
 *
 * 使用系统工具管理登录项、权限记录和 LaunchServices。
 * - tccutil / lsregister 失败只警告并打印可复制的手工命令，继续后续步骤，最终退出码 1。
 * - 默认保留 ~/Library/Application Support/soul-touch/，只有显式 --purge 才删除。
 * - --dry-run 只读：不 pkill、不执行包内二进制、不 tccutil、不 lsregister、不改任何文件。
 *
 * 用法：
 *   node scripts/uninstall.mjs [--dry-run] [--yes] [--app <path>] [--purge]
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const APP_NAME = 'SoulTouch';
const BUNDLE_ID = 'io.github.aeeo.SoulTouch';
const DEFAULT_APP = '/Applications/SoulTouch.app';
const SUPPORT_DIR = path.join(os.homedir(), 'Library', 'Application Support', 'soul-touch');
// 顺序与 tools/mac-app-install.mjs 的 TCC_SERVICES 一致。
const TCC_SERVICES = ['Accessibility', 'ScreenCapture'];
const LSREGISTER =
  '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister';
const STOP_TIMEOUT_MS = 3000;
const STOP_POLL_MS = 100;

const USAGE = `用法：
  node scripts/uninstall.mjs [选项]

选项：
  --dry-run        只打印六步卸载计划，零副作用
  --yes, -y        不询问，直接执行；非交互环境（stdin 不是 TTY）必须带
  --app <path>     目标 .app，默认 ${DEFAULT_APP}
  --purge          同时删除支持目录 ${SUPPORT_DIR}
                   默认保留配置、使用统计与热力图
  --help, -h       显示本帮助

脚本不调用 sudo。六步顺序：退出 SoulTouch → 注销登录项 → 重置 TCC
（Accessibility、ScreenCapture）→ 注销 LaunchServices → 删除 App →
处理支持目录。任一步失败不回退已完成的步骤。
`;

class UsageError extends Error {}

/** 目标 App 身份不符：不是用法问题，不打印帮助提示。 */
class IdentityError extends UsageError {}

function log(message) {
  console.log(message);
}

function warn(message) {
  console.error(message);
}

function sleep(milliseconds) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, milliseconds);
}

function parseArgs(argv) {
  const options = {
    dryRun: false,
    yes: false,
    purge: false,
    help: false,
    app: DEFAULT_APP,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === '--dry-run') {
      options.dryRun = true;
    } else if (arg === '--yes' || arg === '-y') {
      options.yes = true;
    } else if (arg === '--purge') {
      options.purge = true;
    } else if (arg === '--help' || arg === '-h') {
      options.help = true;
    } else if (arg === '--app') {
      const value = argv[index + 1];
      if (!value || value.startsWith('--')) {
        throw new UsageError('--app 需要一个路径。');
      }
      options.app = value;
      index += 1;
    } else if (arg.startsWith('--app=')) {
      const value = arg.slice('--app='.length);
      if (!value) {
        throw new UsageError('--app 需要一个路径。');
      }
      options.app = value;
    } else {
      throw new UsageError(`未知参数：${arg}`);
    }
  }
  return options;
}

function expandHome(value) {
  if (value === '~') return os.homedir();
  if (value.startsWith('~/')) return path.join(os.homedir(), value.slice(2));
  return value;
}

/** realpath；目标不存在时解析最近的已存在父目录，顺带处理 /tmp → /private/tmp。 */
function canonicalPath(value) {
  const resolved = path.resolve(expandHome(value));
  try {
    return fs.realpathSync(resolved);
  } catch {
    // 继续向父目录找。
  }
  let parent = path.dirname(resolved);
  const tail = [path.basename(resolved)];
  while (parent !== path.dirname(parent)) {
    try {
      return path.join(fs.realpathSync(parent), ...tail);
    } catch {
      tail.unshift(path.basename(parent));
      parent = path.dirname(parent);
    }
  }
  return resolved;
}

function resolveAppPath(raw) {
  const resolved = path.resolve(expandHome(raw));
  if (!/\.app$/i.test(resolved)) {
    throw new UsageError(`--app 必须以 .app 结尾：${resolved}`);
  }
  const app = canonicalPath(resolved);
  if (!/\.app$/i.test(app)) {
    throw new UsageError(`--app 解析后必须以 .app 结尾：${app}`);
  }
  const forbidden = new Set(['/', os.homedir(), '/Applications']);
  if (forbidden.has(app) || forbidden.has(resolved)) {
    throw new UsageError(`--app 不能指向 ${resolved}。`);
  }
  return app;
}

/** 只读 Info.plist，拿 bundle id 与可执行名；读不到就退出 2，避免 reset 错对象。 */
function readAppInfo(appPath) {
  const plist = path.join(appPath, 'Contents', 'Info.plist');
  if (!fs.existsSync(plist)) {
    throw new UsageError(`读不到 ${plist}：目标 App 缺少 Info.plist。`);
  }
  const result = spawnSync('plutil', ['-convert', 'json', '-o', '-', plist], {
    encoding: 'utf8',
  });
  if (result.error) {
    throw new UsageError(`读不到 ${plist}：${result.error.message}`);
  }
  if (result.status !== 0) {
    throw new UsageError(`读不到 ${plist}：${(result.stderr || '').trim()}`);
  }
  let info;
  try {
    info = JSON.parse(result.stdout);
  } catch {
    throw new UsageError(`读不到 ${plist} 的内容。`);
  }
  const bundleId = info && typeof info.CFBundleIdentifier === 'string'
    ? info.CFBundleIdentifier.trim()
    : '';
  if (!bundleId) {
    throw new UsageError(`读不到 ${plist} 的 CFBundleIdentifier。`);
  }
  if (bundleId !== BUNDLE_ID) {
    throw new IdentityError(`这不是 SoulTouch（读到 ${bundleId}），已中止`);
  }
  const executable = typeof info.CFBundleExecutable === 'string' && info.CFBundleExecutable.trim()
    ? info.CFBundleExecutable.trim()
    : APP_NAME;
  return { bundleId, executable };
}

function runningPids(name) {
  const result = spawnSync('pgrep', ['-x', name], { encoding: 'utf8' });
  if (result.error || result.status !== 0) return [];
  return result.stdout
    .split('\n')
    .map((line) => line.trim())
    .filter(Boolean);
}

/** 只做读操作，dry-run 与执行路径共用。 */
function buildPlan(options) {
  const app = resolveAppPath(options.app);
  const appExists = fs.existsSync(app);
  let bundleId = null;
  let executable = APP_NAME;
  if (appExists) {
    const info = readAppInfo(app);
    bundleId = info.bundleId;
    executable = info.executable;
  }
  return {
    app,
    appExists,
    bundleId,
    executable,
    supportExists: fs.existsSync(SUPPORT_DIR),
    pids: runningPids(executable),
    options,
  };
}

function formatPlan(plan, dryRun) {
  const { app, appExists, bundleId, executable, pids, options } = plan;
  const bundleLabel = bundleId || '<bundle-id>';
  const lines = [];
  lines.push(dryRun ? '卸载计划（--dry-run，不会改动任何东西）' : '卸载计划');
  lines.push(`  目标 App：${app}${appExists ? '' : '（不存在，将跳过）'}`);
  lines.push(`  bundle id：${bundleLabel}`);
  lines.push(`  进程：${pids.length > 0 ? pids.join(', ') : '未运行'}`);
  lines.push('');
  lines.push(`  [1/6] 退出 ${APP_NAME}：pkill -x ${executable}（最多等 3 秒）`);
  lines.push(
    `  [2/6] 注销登录项：${path.join(app, 'Contents', 'MacOS', executable)} --uninstall-login-item`,
  );
  lines.push(
    `  [3/6] 重置 TCC：tccutil reset Accessibility ${bundleLabel}；tccutil reset ScreenCapture ${bundleLabel}`,
  );
  lines.push(`  [4/6] 注销 LaunchServices：${LSREGISTER} -u ${app}`);
  lines.push(`  [5/6] 删除 App：${app}`);
  if (options.purge) {
    lines.push(`  [6/6] 删除支持目录：${SUPPORT_DIR}（--purge）`);
  } else {
    lines.push(`  [6/6] 保留支持目录：${SUPPORT_DIR}（未加 --purge，不删除）`);
  }
  lines.push('');
  if (dryRun) {
    lines.push('以上只是计划，未执行任何步骤；去掉 --dry-run 后执行。');
  }
  return lines.join('\n');
}

/** confirm() 的 UsageError 转成退出码 2；取消返回 false，无法确认返回 null。 */
async function confirmOrReport(plan) {
  try {
    return await confirm(plan);
  } catch (error) {
    if (error instanceof UsageError) {
      reportUsageError(error);
      return null;
    }
    throw error;
  }
}

async function confirm(plan) {
  if (plan.options.yes) return true;
  if (!process.stdin.isTTY) {
    throw new UsageError('非交互环境需要加 --yes 才能执行卸载。');
  }
  log(formatPlan(plan, false));
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  try {
    const answer = await rl.question('继续卸载？[y/N] ');
    if (!/^y(es)?$/i.test(answer.trim())) {
      log('已取消。');
      return false;
    }
  } finally {
    rl.close();
  }
  return true;
}

function stopProcess(plan) {
  if (plan.pids.length === 0) {
    log(`  ${plan.executable} 未在运行，跳过。`);
    return null;
  }
  log(`  pkill -x ${plan.executable}（pid ${plan.pids.join(', ')}）`);
  const result = spawnSync('pkill', ['-x', plan.executable], { stdio: 'ignore' });
  if (result.error) {
    return `pkill 失败：${result.error.message}`;
  }
  const deadline = Date.now() + STOP_TIMEOUT_MS;
  let alive = runningPids(plan.executable);
  while (alive.length > 0 && Date.now() < deadline) {
    sleep(STOP_POLL_MS);
    alive = runningPids(plan.executable);
  }
  if (alive.length > 0) {
    return (
      `${plan.executable} 进程 3 秒内没有退出（pid ${alive.join(', ')}），已中止；` +
      `请先手动退出 ${plan.executable} 后重跑。`
    );
  }
  log(`  已退出 ${plan.executable}。`);
  return null;
}

function uninstallLoginItem(plan) {
  const executable = path.join(plan.app, 'Contents', 'MacOS', plan.executable);
  if (!fs.existsSync(executable)) {
    warn(`  包内可执行文件不存在：${executable}`);
    warn(`  请去 系统设置 › 通用 › 登录项 移除 ${APP_NAME}。`);
    return `登录项未清理：${executable} 不存在`;
  }
  const result = spawnSync(executable, ['--uninstall-login-item'], { stdio: 'inherit' });
  if (result.error) {
    warn(`  登录项未清理：无法执行 ${executable}（${result.error.message}）。`);
    warn(`  请去 系统设置 › 通用 › 登录项 移除 ${APP_NAME}。`);
    return '登录项注销失败';
  }
  if (result.status !== 0) {
    warn(`  登录项未清理：--uninstall-login-item 退出码 ${result.status}。`);
    warn(`  请去 系统设置 › 通用 › 登录项 移除 ${APP_NAME}。`);
    return `登录项注销失败（退出码 ${result.status}）`;
  }
  return null;
}

function resetTcc(plan) {
  const failures = [];
  for (const service of TCC_SERVICES) {
    const result = spawnSync('tccutil', ['reset', service, plan.bundleId], {
      encoding: 'utf8',
    });
    if (result.error || result.status !== 0) {
      const detail = (result.stderr || result.stdout || result.error?.message || '').trim();
      warn(`  tccutil reset ${service} 失败${detail ? `：${detail}` : ''}`);
      failures.push(service);
    } else {
      log(`  已重置 TCC：${service} ${plan.bundleId}`);
    }
  }
  if (failures.length > 0) {
    warn('  如需手工清理，在终端执行：');
    for (const service of TCC_SERVICES) {
      warn(`    tccutil reset ${service} ${plan.bundleId}`);
    }
    return `TCC 重置没有全部成功（${failures.join('、')}）`;
  }
  return null;
}

function unregisterLaunchServices(plan) {
  const result = spawnSync(LSREGISTER, ['-u', plan.app], { encoding: 'utf8' });
  if (result.error || result.status !== 0) {
    const detail = (result.stderr || result.stdout || result.error?.message || '').trim();
    warn(`  lsregister -u 失败${detail ? `：${detail}` : ''}`);
    warn(`  如需手工清理：${LSREGISTER} -u ${plan.app}`);
    return 'LaunchServices 注销失败';
  }
  log(`  已注销 LaunchServices：${plan.app}`);
  return null;
}

function removeApp(plan) {
  try {
    fs.rmSync(plan.app, { recursive: true, force: true });
  } catch (error) {
    warn(`  删除失败：${error.message}`);
    if (error.code === 'EACCES' || error.code === 'EPERM') {
      warn(`  如需手工删除：rm -rf ${plan.app}`);
    }
    return `删除 App 失败：${error.message}`;
  }
  if (fs.existsSync(plan.app)) {
    warn(`  App 仍存在：${plan.app}`);
    return `删除后 App 仍存在：${plan.app}`;
  }
  log(`  已删除：${plan.app}`);
  return null;
}

function handleSupportDir(plan) {
  if (!fs.existsSync(SUPPORT_DIR)) {
    log('  支持目录不存在，无需保留/删除。');
    return null;
  }
  if (!plan.options.purge) {
    log(`  保留：${SUPPORT_DIR}（未加 --purge）`);
    return null;
  }
  try {
    fs.rmSync(SUPPORT_DIR, { recursive: true, force: true });
  } catch (error) {
    warn(`  删除支持目录失败：${error.message}`);
    return `删除支持目录失败：${error.message}`;
  }
  if (fs.existsSync(SUPPORT_DIR)) {
    warn(`  支持目录仍存在：${SUPPORT_DIR}`);
    return `删除后支持目录仍存在：${SUPPORT_DIR}`;
  }
  log(`  已删除：${SUPPORT_DIR}`);
  return null;
}

function finish(failures) {
  if (failures.length === 0) {
    log('完成。');
    return 0;
  }
  warn(`卸载未完全成功（${failures.length} 项失败），见上面的警告。`);
  return 1;
}

function executePlan(plan) {
  const failures = [];
  const step = (index, title, action) => {
    log(`[${index}/6] ${title}`);
    const failure = action();
    if (failure) {
      failures.push(failure);
      warn(`  失败：${failure}`);
      return false;
    }
    return true;
  };

  if (!step(1, `退出 ${plan.executable}`, () => stopProcess(plan))) {
    return finish(failures);
  }
  step(2, '注销登录项', () => uninstallLoginItem(plan));
  step(3, '重置 TCC', () => resetTcc(plan));
  step(4, '注销 LaunchServices', () => unregisterLaunchServices(plan));
  if (!step(5, '删除 App', () => removeApp(plan))) {
    return finish(failures);
  }
  step(6, '处理支持目录', () => handleSupportDir(plan));
  return finish(failures);
}

function reportUsageError(error) {
  if (error instanceof IdentityError) {
    warn(error.message);
    process.exitCode = 2;
    return;
  }
  warn(`错误：${error.message}`);
  warn('加 --help 查看用法。');
  process.exitCode = 2;
}

/** 被直接执行时才跑 main；测试 import 常量时不触发。 */
function invokedDirectly() {
  const entry = process.argv[1];
  if (!entry) return false;
  try {
    return fs.realpathSync(entry) === fs.realpathSync(fileURLToPath(import.meta.url));
  } catch {
    return false;
  }
}

async function main() {
  let options;
  try {
    options = parseArgs(process.argv.slice(2));
  } catch (error) {
    if (error instanceof UsageError) {
      reportUsageError(error);
      return;
    }
    throw error;
  }

  if (options.help) {
    log(USAGE);
    process.exitCode = 0;
    return;
  }

  let plan;
  try {
    plan = buildPlan(options);
  } catch (error) {
    if (error instanceof UsageError) {
      reportUsageError(error);
      return;
    }
    throw error;
  }

  if (options.dryRun) {
    log(formatPlan(plan, true));
    process.exitCode = 0;
    return;
  }

  if (!plan.appExists) {
    log(`未安装：${plan.app} 不存在，无需卸载。`);
    if (options.purge && plan.supportExists) {
      const proceed = await confirmOrReport(plan);
      if (proceed === null) return;
      if (!proceed) {
        process.exitCode = 0;
        return;
      }
      log('[6/6] 处理支持目录');
      const failure = handleSupportDir(plan);
      process.exitCode = finish(failure ? [failure] : []);
      return;
    }
    process.exitCode = 0;
    return;
  }

  const proceed = await confirmOrReport(plan);
  if (proceed === null) return;
  if (!proceed) {
    process.exitCode = 0;
    return;
  }

  log('开始卸载。');
  process.exitCode = executePlan(plan);
}

if (invokedDirectly()) {
  main().catch((error) => {
    warn(`卸载失败：${error.message}`);
    process.exitCode = 1;
  });
}

export { BUNDLE_ID };