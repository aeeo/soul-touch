/**
 * 配置文件的读取 / 解析 / 备份 / 原子写。
 *
 * 约定：
 *   - 仓库里的 `config.example.json` 是默认模板，reset 直接以它为准；
 *   - 写入前先备份现有文件到同级 `backups/`，保留最近 10 份，权限 0600；
 *   - 单份配置上限 64KB，超出明确报错，不静默截断；
 *   - 写入用「同目录临时文件 + fsync + rename」，失败时删除临时文件并抛错；
 *   - 只读取原文，不做旧格式运行时迁移。
 *
 * 这个模块只管字节，不做业务校验；校验在 validator.mjs。
 */
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { resolvePaths } from './paths.mjs';

export const MAX_CONFIG_BYTES = 64 * 1024;
export const MAX_BACKUPS = 10;
const BACKUP_RE = /^config\..+\.json$/;
// 与 Swift ConfigStore.backupSortKey 对齐：config.<ISO8601>[-n].json
const BACKUP_NAME_RE = /^config\.(\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z)(?:-(\d+))?\.json$/;
const DIR_MODE = 0o700;
const FILE_MODE = 0o600;

/** 配置相关的可预期失败：调用方应把 message 原样呈现给用户。 */
export class ConfigError extends Error {
  constructor(message, options = {}) {
    super(message, options);
    this.name = 'ConfigError';
  }
}

const errText = (e) => (e && e.message ? e.message : String(e));

/** 读取仓库模板的原始文本（只读）。 */
export function defaultConfigText(p = resolvePaths()) {
  try {
    return fs.readFileSync(p.exampleFile, 'utf8');
  } catch (e) {
    throw new ConfigError(`读取默认配置模板失败：${p.exampleFile}：${errText(e)}`);
  }
}

/** 解析仓库模板；模板坏掉属于仓库问题，直接报错。 */
export function defaultConfig(p = resolvePaths()) {
  const text = defaultConfigText(p);
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch (e) {
    throw new ConfigError(`默认配置模板不是合法 JSON：${p.exampleFile}：${errText(e)}`);
  }
  return parsed;
}

function stop(errors, message) {
  errors.push({ path: '', message });
}

/**
 * 读配置。永不因为「文件不存在」抛错；读失败、超大、JSON 坏掉都放进 errors，
 * 由 status / config_get 交给调用方显示，而不是让整个 MCP 调用崩掉。
 *
 * 不转换旧版本；
 * `raw` 仍是磁盘原文，不自动写盘。
 *
 * @returns {{path:string, exists:boolean, raw:string|null, parsed:any|null,
 *   errors:{path:string,message:string}[], defaults:any|null, migrated:boolean}}
 */
export function readConfig(p = resolvePaths()) {
  const errors = [];
  let defaults = null;
  try {
    defaults = defaultConfig(p);
  } catch (e) {
    stop(errors, errText(e));
  }

  let stat;
  try {
    stat = fs.statSync(p.configFile);
  } catch (e) {
    if (e.code === 'ENOENT') {
      return { path: p.configFile, exists: false, raw: null, parsed: null, errors, defaults, migrated: false };
    }
    stop(errors, `读取配置失败：${p.configFile}：${errText(e)}`);
    return { path: p.configFile, exists: false, raw: null, parsed: null, errors, defaults, migrated: false };
  }

  if (!stat.isFile()) {
    stop(errors, `配置路径不是普通文件：${p.configFile}`);
    return { path: p.configFile, exists: true, raw: null, parsed: null, errors, defaults, migrated: false };
  }
  if (stat.size > MAX_CONFIG_BYTES) {
    stop(errors, `配置文件 ${stat.size} 字节，超过 ${MAX_CONFIG_BYTES} 字节上限：${p.configFile}`);
    return { path: p.configFile, exists: true, raw: null, parsed: null, errors, defaults, migrated: false };
  }

  let raw;
  try {
    raw = fs.readFileSync(p.configFile, 'utf8');
  } catch (e) {
    stop(errors, `读取配置失败：${p.configFile}：${errText(e)}`);
    return { path: p.configFile, exists: true, raw: null, parsed: null, errors, defaults, migrated: false };
  }

  let parsed = null;
  let migrated = false;
  try {
    parsed = JSON.parse(raw);
  } catch (e) {
    stop(errors, `JSON 解析失败：${errText(e)}`);
  }
  return { path: p.configFile, exists: true, raw, parsed, errors, defaults, migrated };
}

/** 将配置对象序列化为写入磁盘的文本（2 空格缩进 + 末尾换行）。 */
export function serializeConfig(config) {
  return `${JSON.stringify(config, null, 2)}\n`;
}

export function assertSize(text) {
  const bytes = Buffer.byteLength(text, 'utf8');
  if (bytes > MAX_CONFIG_BYTES) {
    throw new ConfigError(`配置过大：${bytes} 字节，超过 ${MAX_CONFIG_BYTES} 字节上限`);
  }
  return bytes;
}

const stamp = (d = new Date()) => d.toISOString().replace(/[:.]/g, '-');

function uniqueBackupPath(dir) {
  const base = `config.${stamp()}`;
  let candidate = path.join(dir, `${base}.json`);
  let n = 2;
  while (fs.existsSync(candidate)) {
    candidate = path.join(dir, `${base}-${n}.json`);
    n += 1;
  }
  return candidate;
}

/**
 * 备份现有配置。文件不存在返回 null（第一次保存没有可备份的内容）。
 * 备份失败一律抛错：宁可这次不写，也不能在没备份的情况下覆盖。
 */
export function backupConfig(p = resolvePaths()) {
  let stat;
  try {
    stat = fs.statSync(p.configFile);
  } catch (e) {
    if (e.code === 'ENOENT') return null;
    throw new ConfigError(`读取配置失败，无法备份：${p.configFile}：${errText(e)}`);
  }
  if (!stat.isFile()) {
    throw new ConfigError(`配置路径不是普通文件，拒绝覆盖：${p.configFile}`);
  }

  try {
    fs.mkdirSync(p.backupDir, { recursive: true, mode: DIR_MODE });
    // mkdir 的 mode 只对新建目录生效；已有目录也收紧到 0700，与 Swift 每次保存都 chmod 一致。
    fs.chmodSync(p.backupDir, DIR_MODE);
  } catch (e) {
    throw new ConfigError(`创建备份目录失败：${p.backupDir}：${errText(e)}`);
  }

  const target = uniqueBackupPath(p.backupDir);
  try {
    fs.copyFileSync(p.configFile, target);
    fs.chmodSync(target, FILE_MODE);
  } catch (e) {
    try {
      fs.unlinkSync(target);
    } catch {}
    throw new ConfigError(`备份失败：${target}：${errText(e)}`);
  }

  pruneBackups(p.backupDir);
  return target;
}

/**
 * 同一毫秒内的碰撞备份带 `-2`、`-3` 后缀；直接按字符串排会把它排到 base 前面，
 * 裁剪时可能删掉较新的那份。这里按「时间戳 + 序号」排，与 Swift 侧一致。
 */
function backupSortKey(name) {
  const match = BACKUP_NAME_RE.exec(name);
  if (!match) return [name, 1];
  return [match[1], match[2] ? Number(match[2]) : 1];
}

function compareBackups(a, b) {
  const [aStamp, aIndex] = backupSortKey(a);
  const [bStamp, bIndex] = backupSortKey(b);
  if (aStamp !== bStamp) return aStamp < bStamp ? -1 : 1;
  return aIndex - bIndex;
}

/** 只保留最近 MAX_BACKUPS 份；清理失败也报错，避免「以为有保留策略」。 */
export function pruneBackups(dir) {
  let names;
  try {
    names = fs
      .readdirSync(dir)
      .filter((name) => BACKUP_RE.test(name))
      .sort(compareBackups)
      .reverse();
  } catch (e) {
    if (e.code === 'ENOENT') return;
    throw new ConfigError(`读取备份目录失败：${dir}：${errText(e)}`);
  }

  for (const name of names.slice(MAX_BACKUPS)) {
    const file = path.join(dir, name);
    try {
      fs.unlinkSync(file);
    } catch (e) {
      throw new ConfigError(`清理旧备份失败：${file}：${errText(e)}`);
    }
  }
}

/** 列出备份（旧到新），供状态与诊断展示。 */
export function listBackups(p = resolvePaths()) {
  try {
    return fs
      .readdirSync(p.backupDir)
      .filter((name) => BACKUP_RE.test(name))
      .sort(compareBackups)
      .map((name) => path.join(p.backupDir, name));
  } catch (e) {
    if (e.code === 'ENOENT') return [];
    throw new ConfigError(`读取备份目录失败：${p.backupDir}：${errText(e)}`);
  }
}

/**
 * 原子写配置：同目录临时文件 → fsync → rename → chmod 0600。
 * 任何一步失败都清理临时文件并抛出带路径的错误。
 */
export function atomicWriteConfig(p, text) {
  const bytes = assertSize(text);
  const dir = path.dirname(p.configFile);

  try {
    fs.mkdirSync(dir, { recursive: true, mode: DIR_MODE });
  } catch (e) {
    throw new ConfigError(`创建配置目录失败：${dir}：${errText(e)}`);
  }

  const tmp = path.join(
    dir,
    `.config.${process.pid}.${Date.now()}.${randomBytes(4).toString('hex')}.tmp`,
  );
  let fd = null;
  try {
    fd = fs.openSync(tmp, 'wx', FILE_MODE);
    fs.writeFileSync(fd, text, 'utf8');
    fs.fsyncSync(fd);
    fs.fchmodSync(fd, FILE_MODE);
    fs.closeSync(fd);
    fd = null;
    fs.renameSync(tmp, p.configFile);
  } catch (e) {
    if (fd !== null) {
      try {
        fs.closeSync(fd);
      } catch {}
    }
    try {
      fs.unlinkSync(tmp);
    } catch {}
    throw new ConfigError(`写入配置失败：${p.configFile}：${errText(e)}`);
  }
  return { path: p.configFile, bytes };
}

// macOS 的 lockf -k 与 Swift flock 共用锁，进程结束后由内核释放。
const lockedWrite = `
  import { readFileSync } from 'node:fs';
  import { writeConfigTransaction } from ${JSON.stringify(import.meta.url)};
  try {
    const { paths, text } = JSON.parse(readFileSync(0, 'utf8'));
    process.stdout.write(JSON.stringify(writeConfigTransaction(paths, text)));
  } catch (error) {
    process.stderr.write(error.message);
    process.exitCode = 1;
  }
`;

export function writeConfigTransaction(p, text) {
  assertSize(text);
  const backup = backupConfig(p);
  const written = atomicWriteConfig(p, text);
  return { ...written, backup };
}

function writeConfig(p, text) {
  assertSize(text);
  if (process.platform !== 'darwin') return writeConfigTransaction(p, text);

  const lockPath = `${p.configFile}.lock`;
  try {
    fs.mkdirSync(path.dirname(lockPath), { recursive: true, mode: DIR_MODE });
    const flags = fs.constants.O_RDWR | fs.constants.O_CREAT | fs.constants.O_NOFOLLOW;
    fs.closeSync(fs.openSync(lockPath, flags, FILE_MODE));
  } catch (e) {
    throw new ConfigError(`打开配置锁失败：${errText(e)}`);
  }
  const result = spawnSync('/usr/bin/lockf', [
    '-k', '-t', '0', lockPath, process.execPath, '--input-type=module', '-e', lockedWrite,
  ], { input: JSON.stringify({ paths: p, text }), encoding: 'utf8' });
  if (result.status === 75) throw new ConfigError('另一处正在保存配置，请重试。');
  if (result.status !== 0) {
    throw new ConfigError(result.stderr?.trim() || result.error?.message || '无法取得配置锁');
  }
  return JSON.parse(result.stdout);
}

/** 校验通过后的保存：序列化 + 备份 + 原子写。 */
export function saveConfig(p, config) {
  return writeConfig(p, serializeConfig(config));
}

/** 从仓库模板恢复：先备份，再原子写模板原文。 */
export function restoreDefaultConfig(p) {
  return writeConfig(p, defaultConfigText(p));
}
