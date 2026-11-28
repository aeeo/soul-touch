/**
 * soul-touch 的 MCP 工具。
 *
 * 工具名统一使用 soultouch_ 前缀，由 stdio 服务挂载。
 * 原生面板直接经 ConfigStore 读写；外部调用通过 MCP 的配置操作。
 *
 * 只读边界：这里不写系统触控板 defaults、不申请权限；只有 soultouch_open 通过 URL 唤醒 App，不启停其它进程。
 * 唯一会写的文件是 soul-touch 自己的 config.json 与 backups/。
 */
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { resolvePaths, visiblePaths } from '../lib/paths.mjs';
import {
  readConfig,
  saveConfig,
  restoreDefaultConfig,
  defaultConfig,
  listBackups,
  MAX_CONFIG_BYTES,
} from '../lib/config.mjs';
import { validateConfig } from '../lib/validator.mjs';
import { systemConflictSnapshot } from '../lib/conflicts.mjs';
import { ACTIONS, SYSTEM_ACTION_IDS } from '../lib/actions.mjs';
import { PRESETS } from '../lib/presets.mjs';

const emptySchema = { type: 'object', properties: {}, additionalProperties: false };

const errText = (e) => (e && e.message ? e.message : String(e));

/* ------------------------------------------------------------------ */
/* 运行时快照与进程                                                     */
/* ------------------------------------------------------------------ */

/**
 * 读 runtime.json。App 还没实现 runtime 时不报错，只返回 running:false。
 * pid 必须用 process.kill(pid, 0) 回查：文件可能来自上一次崩溃，陈旧文件不能算运行中。
 */
function readRuntime(p) {
  let stat;
  try {
    stat = fs.statSync(p.runtimeFile);
  } catch (e) {
    if (e.code === 'ENOENT') {
      return {
        path: p.runtimeFile,
        exists: false,
        parsed: null,
        error: null,
        updatedAt: null,
        pid: null,
        running: false,
        stale: false,
      };
    }
    return {
      path: p.runtimeFile,
      exists: false,
      parsed: null,
      error: `读取运行时快照失败：${errText(e)}`,
      updatedAt: null,
      pid: null,
      running: false,
      stale: false,
    };
  }

  if (!stat.isFile()) {
    return {
      path: p.runtimeFile,
      exists: true,
      parsed: null,
      error: '运行时快照不是普通文件',
      updatedAt: null,
      pid: null,
      running: false,
      stale: true,
    };
  }

  let parsed = null;
  let error = null;
  try {
    parsed = JSON.parse(fs.readFileSync(p.runtimeFile, 'utf8'));
  } catch (e) {
    error = `运行时快照不是合法 JSON：${errText(e)}`;
  }

  const pid = parsed && Number.isInteger(parsed.pid) ? parsed.pid : null;
  let running = false;
  let pidError = null;
  if (pid !== null && pid > 1) {
    try {
      process.kill(pid, 0);
      running = true;
    } catch (e) {
      if (e.code === 'EPERM') running = true;
      else pidError = e.code || errText(e);
    }
  } else if (pid !== null) {
    pidError = 'invalid-pid';
  }

  return {
    path: p.runtimeFile,
    exists: true,
    parsed,
    error,
    updatedAt: stat.mtime.toISOString(),
    pid,
    running,
    stale: !running,
    pidError,
  };
}

function permissionValue(v) {
  if (typeof v === 'boolean') return v;
  if (typeof v === 'string') {
    const s = v.toLowerCase();
    if (['granted', 'allowed', 'yes', 'true'].includes(s)) return true;
    if (['denied', 'blocked', 'no', 'false'].includes(s)) return false;
    if (s === 'unknown') return 'unknown';
  }
  if (v && typeof v === 'object') {
    // 兼容 { status: 'granted' } 这类形状。
    if ('granted' in v) return permissionValue(v.granted);
    if ('status' in v) return permissionValue(v.status);
  }
  return 'unknown';
}

function permissionsFrom(runtime) {
  const parsed = runtime.parsed && typeof runtime.parsed === 'object' ? runtime.parsed : null;
  const source = parsed ? parsed.permissions || parsed : {};
  const fromRuntime = Boolean(parsed) && runtime.exists && !runtime.error;
  return {
    accessibility: fromRuntime ? permissionValue(source.accessibility) : 'unknown',
    screenRecording: fromRuntime ? permissionValue(source.screenRecording) : 'unknown',
    source: fromRuntime ? 'runtime' : 'unknown',
    stale: fromRuntime ? runtime.stale : false,
  };
}

function lastErrorFrom(runtime) {
  const parsed = runtime.parsed;
  if (!parsed || typeof parsed !== 'object') return null;
  return typeof parsed.lastError === 'string' && parsed.lastError ? parsed.lastError : null;
}

function appStatus(runtime) {
  return {
    running: runtime.running,
    pid: runtime.running ? runtime.pid : null,
    pidFile: runtime.pid,
    runtimePath: runtime.path,
    runtimeExists: runtime.exists,
    updatedAt: runtime.updatedAt,
    stale: runtime.stale,
    error: runtime.error,
    pidError: runtime.pidError || null,
    startedAt:
      runtime.parsed && typeof runtime.parsed.startedAt === 'string'
        ? runtime.parsed.startedAt
        : null,
    lastError: lastErrorFrom(runtime),
  };
}

/* ------------------------------------------------------------------ */
/* 配置辅助                                                             */
/* ------------------------------------------------------------------ */

function configSummary(p) {
  const cfg = readConfig(p);
  const errors = [...cfg.errors];
  let validation = null;

  if (cfg.parsed) {
    validation = validateConfig(cfg.parsed);
    errors.push(...validation.errors);
  }

  return {
    cfg,
    validation,
    summary: {
      path: cfg.path,
      exists: cfg.exists,
      valid: Boolean(cfg.exists && !cfg.errors.length && validation && validation.valid),
      errors,
    },
  };
}

function conflictSnapshotFor(validation) {
  const config = validation && validation.normalized ? validation.normalized : { gestures: [] };
  return systemConflictSnapshot(config);
}

/**
 * App 自己写入 runtime.json 的实际生效快照（runtimeEffective）。
 *
 * MCP 自算的 conflicts 是独立诊断，两者不能互相冒充：这里只读 App 写下的
 * `systemConflicts{report,scrollGuard,appRunning}`，App 没运行或字段缺失时
 * 明确返回 available:false，绝不猜测 scrollGuard 的 true/false。
 */
function runtimeEffectiveFrom(runtime) {
  const unavailable = () => ({
    available: false,
    note: 'App 未运行或尚未写入系统手势快照',
  });
  if (!runtime.running) return unavailable();

  const parsed = runtime.parsed;
  if (!parsed || typeof parsed !== 'object') return unavailable();
  const source = parsed.systemConflicts;
  if (!source || typeof source !== 'object' || Array.isArray(source)) return unavailable();

  const { report, scrollGuard, appRunning } = source;
  if (!report || typeof report !== 'object' || Array.isArray(report)) return unavailable();
  if (!scrollGuard || typeof scrollGuard !== 'object' || Array.isArray(scrollGuard)) {
    return unavailable();
  }
  const { configured, installed, active } = scrollGuard;
  if (
    typeof configured !== 'boolean'
    || typeof installed !== 'boolean'
    || typeof active !== 'boolean'
  ) {
    return unavailable();
  }
  if (typeof appRunning !== 'boolean') return unavailable();

  return {
    available: true,
    note: null,
    report,
    scrollGuard: { configured, installed, active },
    appRunning,
  };
}

function validateOrThrow(input) {
  const result = validateConfig(input);
  if (result.valid) return result;

  const detail = result.errors
    .map((e) => `${e.path || '(root)'}: ${e.message}`)
    .join('；');
  const error = new Error(`配置校验失败：${detail}`);
  error.errors = result.errors;
  error.status = 400;
  throw error;
}

/* ------------------------------------------------------------------ */
/* doctor 辅助（全部只读）                                             */
/* ------------------------------------------------------------------ */

/** 只检查可写性，不创建任何目录。 */
function checkWritable(target) {
  let current = target;
  for (;;) {
    try {
      const stat = fs.statSync(current);
      if (!stat.isDirectory()) return { ok: false, reason: `不是目录：${current}`, nearest: current };
      break;
    } catch (e) {
      if (e.code !== 'ENOENT') return { ok: false, reason: errText(e), nearest: current };
      const parent = path.dirname(current);
      if (parent === current) return { ok: false, reason: '找不到可写的父目录', nearest: current };
      current = parent;
    }
  }
  try {
    fs.accessSync(current, fs.constants.W_OK);
    return { ok: true, reason: null, nearest: current };
  } catch (e) {
    return { ok: false, reason: `没有写权限：${current}`, nearest: current };
  }
}

const GESTURE_TOOLS = ['AppSwipe', 'Glide', 'BetterTouchTool', 'Middle'];

/** ps 只读扫描已知手势工具；不做 kill、不做匹配之外的判断。 */
function scanGestureTools() {
  try {
    const stdout = execFileSync('ps', ['-Axo', 'pid=,comm='], {
      encoding: 'utf8',
      timeout: 2000,
      maxBuffer: 8 * 1024 * 1024,
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    const detected = [];
    for (const line of stdout.split('\n')) {
      const match = line.trim().match(/^(\d+)\s+(.+)$/);
      if (!match) continue;
      const command = match[2];
      const hit = command.match(/(AppSwipe|BetterTouchTool|Glide|Middle)/i);
      if (!hit) continue;
      const name = GESTURE_TOOLS.find((n) => n.toLowerCase() === hit[1].toLowerCase()) || hit[1];
      if (detected.some((item) => item.name === name)) continue;
      detected.push({ name, pid: Number(match[1]), command });
    }
    return { available: true, error: null, detected };
  } catch (e) {
    return { available: false, error: errText(e), detected: [] };
  }
}

function doctorChecks({ cfg, config, app, permissions, conflicts, gestureTools, writable }) {
  const checks = [];
  const add = (id, title, status, message) => checks.push({ id, title, status, message });

  if (!cfg.exists) {
    add('config-exists', '配置文件', 'warn', `尚未创建，首次保存时会写入 ${cfg.path}`);
  } else if (cfg.errors.length) {
    add('config-exists', '配置文件', 'fail', `读取或解析失败：${cfg.errors[0].message}`);
  } else if (!config.valid) {
    add('config-valid', '配置校验', 'fail', config.errors[0]?.message || '配置无效');
  } else {
    add('config-valid', '配置校验', 'ok', '结构、范围与触发器均有效');
  }

  add(
    'config-writable',
    '配置可写',
    writable.ok ? 'ok' : 'fail',
    writable.ok ? `${cfg.path} 可写` : writable.reason,
  );

  add(
    'app-built',
    'App 构建产物',
    app.built ? 'ok' : 'warn',
    app.built ? app.artifact : `未找到 ${app.artifact}，先跑 node scripts/build.mjs`,
  );

  add(
    'app-running',
    'App 运行状态',
    app.running ? 'ok' : 'off',
    app.running ? `运行中，pid ${app.pid}` : app.runtimeExists ? 'runtime.json 存在但 pid 已失效' : '未运行（也没有 runtime.json）',
  );

  const permissionUnknown =
    permissions.accessibility === 'unknown' || permissions.screenRecording === 'unknown';
  add(
    'permissions',
    '权限快照',
    permissionUnknown ? 'warn' : 'ok',
    permissionUnknown
      ? 'App 尚未写 runtime.json，权限未知；这只是一份快照，不代表未授权'
      : `辅助功能 ${permissions.accessibility === true ? '已授权' : '未授权'}；屏幕录制 ${
          permissions.screenRecording === true ? '已授权' : '未授权'
        }`,
  );

  if (!conflicts.available) {
    add('system-gestures', '系统手势冲突', 'warn', `读取系统手势失败：${conflicts.error}`);
  } else if (conflicts.blockedBindingIds.length > 0) {
    add(
      'system-gestures',
      '系统手势冲突',
      'warn',
      `${conflicts.blockedBindingIds.length} 条绑定因系统手势冲突被暂缓（systemConflictPolicy=${conflicts.policy}），可在系统设置里关闭对应手势或改用 warnOnly`,
    );
  } else {
    add(
      'system-gestures',
      '系统手势冲突',
      'ok',
      '未发现已知冲突，不等于系统保证安全',
    );
  }

  if (!gestureTools.available) {
    add('gesture-tools', '手势工具进程', 'warn', `ps 扫描失败：${gestureTools.error}`);
  } else if (gestureTools.detected.length) {
    add(
      'gesture-tools',
      '手势工具进程',
      'warn',
      `检测到 ${gestureTools.detected.map((x) => `${x.name} (${x.pid})`).join('、')}，可能重复响应手势`,
    );
  } else {
    add('gesture-tools', '手势工具进程', 'ok', '未发现 AppSwipe / Glide / BetterTouchTool / Middle');
  }
  return checks;
}

/* ------------------------------------------------------------------ */
/* 工具定义                                                             */
/* ------------------------------------------------------------------ */

export const tools = [
  {
    name: 'soultouch_open',
    description:
      '唤醒 SoulTouch 并打开原生控制面板（macOS）。只启动/激活 App，不直接读写配置；用于 SSP 或外部 Agent 需要人工确认时把面板叫到前台',
    inputSchema: emptySchema,
    handler: async () => {
      if (process.platform !== 'darwin') throw new Error('soultouch_open 只支持 macOS');
      try {
        execFileSync('open', ['soultouch://panel'], { stdio: 'ignore' });
        return { opened: true };
      } catch (error) {
        throw new Error(
          `打开 SoulTouch 失败：${errText(error)}。请先运行 node scripts/install.mjs 安装 App。`,
        );
      }
    },
  },
  {
    name: 'soultouch_status',
    description:
      'soul-touch 的实时状态：配置路径、是否存在与有效、App 是否运行（用 runtime.json 的 pid 回查，不信任陈旧文件）、权限快照、最后错误、系统手势冲突独立诊断（conflicts），以及 App 实际生效的系统手势快照（runtimeEffective，App 未运行或未写入时 available:false）；App 尚未实现 runtime 时返回 running:false，不报错',
    inputSchema: emptySchema,
    handler: async () => {
      const p = resolvePaths();
      const { validation, summary } = configSummary(p);
      const runtime = readRuntime(p);
      let backups = 0;
      let backupError = null;
      try {
        backups = listBackups(p).length;
      } catch (e) {
        backupError = errText(e);
      }
      return {
        checkedAt: new Date().toISOString(),
        config: summary,
        app: appStatus(runtime),
        permissions: permissionsFrom(runtime),
        lastError: lastErrorFrom(runtime),
        conflicts: conflictSnapshotFor(validation),
        runtimeEffective: runtimeEffectiveFrom(runtime),
        backups,
        ...(backupError ? { backupError } : {}),
        limits: { configBytes: MAX_CONFIG_BYTES },
      };
    },
  },
  {
    name: 'soultouch_config_get',
    description:
      '读取 soul-touch 配置原文与解析结果：path/exists/raw/parsed/errors/defaults；文件不存在时 parsed 为 null 并给出仓库默认模板，不会隐式创建文件',
    inputSchema: emptySchema,
    handler: async () => {
      const p = resolvePaths();
      const cfg = readConfig(p);
      return {
        path: cfg.path,
        exists: cfg.exists,
        raw: cfg.raw,
        parsed: cfg.parsed,
        errors: cfg.errors,
        defaults: cfg.defaults,
        // 当前单一格式不执行运行时迁移。
        migrated: cfg.migrated === true,
      };
    },
  },
  {
    name: 'soultouch_config_validate',
    description:
      '只校验不落盘：接受完整 config 对象或 raw JSON 文本（二选一），返回 {valid, errors, normalized, warnings}；错误 path 与 Swift ConfigValidator 对齐，便于调用方按字段定位。都不传时校验当前配置文件',
    inputSchema: {
      type: 'object',
      properties: {
        config: { type: 'object', description: '完整配置对象，与 config.example.json 同形' },
        raw: { type: 'string', description: '完整配置 JSON 文本' },
      },
      additionalProperties: false,
    },
    handler: async ({ config, raw }) => {
      if (config !== undefined && raw !== undefined)
        throw new Error('config 与 raw 只能提供一个');
      if (raw !== undefined) {
        if (typeof raw !== 'string') throw new Error('raw 必须是字符串');
        return validateConfig(raw);
      }
      if (config !== undefined) return validateConfig(config);

      const p = resolvePaths();
      const cfg = readConfig(p);
      if (!cfg.parsed && cfg.errors.length) {
        return { valid: false, errors: cfg.errors, normalized: null, warnings: [], migrated: false };
      }
      const result = validateConfig(cfg.parsed ?? cfg.defaults);
      return { ...result, migrated: cfg.migrated === true || result.migrated === true };
    },
  },
  {
    name: 'soultouch_config_set',
    description:
      '保存完整配置：先按 Swift 规则校验，再备份现有配置到 backups/（保留 10 份、0600），最后原子写 config.json。dryRun 只校验不写。校验失败会拒绝写入并返回逐字段错误',
    inputSchema: {
      type: 'object',
      properties: {
        config: { type: 'object', description: '完整配置对象，与 config.example.json 同形' },
        raw: { type: 'string', description: '完整配置 JSON 文本，会被解析、校验、归一化后保存' },
        dryRun: { type: 'boolean', description: '只校验，不写文件也不产生备份' },
      },
      additionalProperties: false,
    },
    handler: async ({ config, raw, dryRun = false }) => {
      if (config !== undefined && raw !== undefined)
        throw new Error('config 与 raw 只能提供一个');
      if (config === undefined && raw === undefined)
        throw new Error('必须提供 config 或 raw');
      if (raw !== undefined && typeof raw !== 'string') throw new Error('raw 必须是字符串');

      const result = validateOrThrow(raw !== undefined ? raw : config);
      const p = resolvePaths();

      if (dryRun) {
        return {
          saved: false,
          dryRun: true,
          path: p.configFile,
          backup: null,
          normalized: result.normalized,
          warnings: result.warnings,
        };
      }

      const written = saveConfig(p, result.normalized);
      return {
        saved: true,
        dryRun: false,
        path: written.path,
        backup: written.backup,
        bytes: written.bytes,
        normalized: result.normalized,
        warnings: result.warnings,
      };
    },
  },
  {
    name: 'soultouch_config_reset',
    description:
      '从仓库 config.example.json 恢复默认配置：先校验模板，再备份现有配置，最后原子写；dryRun 只预览不写。模板坏掉或备份失败都会明确报错，不会静默成功',
    inputSchema: {
      type: 'object',
      properties: {
        dryRun: { type: 'boolean', description: '只预览将写入的配置，不落盘' },
      },
      additionalProperties: false,
    },
    handler: async ({ dryRun = false } = {}) => {
      const p = resolvePaths();
      const defaults = defaultConfig(p);
      const result = validateOrThrow(defaults);

      if (dryRun) {
        return {
          saved: false,
          dryRun: true,
          path: p.configFile,
          backup: null,
          normalized: result.normalized,
          warnings: result.warnings,
        };
      }

      const written = restoreDefaultConfig(p);
      return {
        saved: true,
        dryRun: false,
        path: written.path,
        backup: written.backup,
        bytes: written.bytes,
        normalized: result.normalized,
        warnings: result.warnings,
      };
    },
  },
  {
    name: 'soultouch_actions',
    description:
      '系统动作目录与手势预设：41 个 system 动作（id / 中文名 / 分类 / 实现方式 / 快捷键或程序）与 8 条推荐手势；外部调用方的动作库与编辑器用它渲染，不在调用方硬编码',
    inputSchema: emptySchema,
    handler: async () => ({
      actions: ACTIONS,
      systemActionIds: SYSTEM_ACTION_IDS,
      presets: PRESETS,
    }),
  },
  {
    name: 'soultouch_doctor',
    description:
      '只读体检：配置文件是否存在/可写/有效、App 构建产物、App 是否运行、权限快照（runtime 或 unknown）、系统手势冲突独立诊断（conflicts）与 App 实际生效快照（runtimeEffective）、已知手势工具进程（ps 只读）。不启停 App、不写系统设置、不申请权限',
    inputSchema: emptySchema,
    handler: async () => {
      const p = resolvePaths();
      const { cfg, validation, summary } = configSummary(p);
      const runtime = readRuntime(p);
      const app = appStatus(runtime);
      const built = fs.existsSync(p.artifactFile);
      const permissions = permissionsFrom(runtime);
      const conflicts = conflictSnapshotFor(validation);
      const gestureTools = scanGestureTools();
      const writable = checkWritable(path.dirname(p.configFile));

      const appInfo = {
        artifact: p.artifactFile,
        built,
        running: app.running,
        pid: app.pid,
        runtimePath: p.runtimeFile,
        runtimeExists: app.runtimeExists,
        stale: app.stale,
        error: app.error,
      };

      return {
        checkedAt: new Date().toISOString(),
        paths: Object.fromEntries(visiblePaths(p)),
        config: { ...summary, writable },
        app: appInfo,
        permissions,
        conflicts,
        runtimeEffective: runtimeEffectiveFrom(runtime),
        gestureTools,
        checks: doctorChecks({
          cfg,
          config: summary,
          app: appInfo,
          permissions,
          conflicts,
          gestureTools,
          writable,
        }),
      };
    },
  },
];