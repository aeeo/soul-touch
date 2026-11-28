/**
 * soul-touch 的文件路径唯一出处。
 *
 * 配置、运行时与状态文件只能落在固定的支持目录
 * `~/Library/Application Support/soul-touch/`，或由显式环境变量覆盖。
 * MCP 工具与外部调用方都不接受任意路径：这里也不提供按参数解析的入口。
 *
 * 所有路径在「调用时」解析而不是模块加载时常量，
 * 测试才能在运行中把三个文件重定向到临时目录。
 */
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath } from 'node:url';

/** soul-touch 项目目录（本文件的上一级）。 */
export const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

/** 默认支持目录的最后两段；不把用户名字硬编码进代码。 */
export const SUPPORT_SUBDIR = 'Library/Application Support/soul-touch';

const expand = (value) => {
  if (typeof value !== 'string' || !value) return '';
  if (value === '~') return os.homedir();
  if (value.startsWith('~/')) return path.join(os.homedir(), value.slice(2));
  return path.resolve(value);
};

/**
 * @param {NodeJS.ProcessEnv} [env]
 * @param {string} [platform]
 * @param {string} [root] soul-touch 目录，测试可替换
 * @returns {{
 *   root: string, home: string, platform: string,
 *   supportDir: string, configFile: string, runtimeFile: string, stateFile: string,
 *   backupDir: string, exampleFile: string, artifactFile: string
 * }}
 */
export function resolvePaths(env = process.env, platform = process.platform, root = ROOT) {
  const home = env.HOME || os.homedir();
  const supportDir = path.join(home, SUPPORT_SUBDIR);

  const configFile = expand(env.SOULTOUCH_CONFIG) || path.join(supportDir, 'config.json');
  const runtimeFile = expand(env.SOULTOUCH_RUNTIME) || path.join(supportDir, 'runtime.json');
  const stateFile = expand(env.SOULTOUCH_STATE) || path.join(supportDir, 'state.json');
  // 备份永远跟着配置文件走：SOULTOUCH_CONFIG 指到哪，备份就在它的同级 backups/。
  // 不读取任何来自调用方的路径，所以不存在「把备份写到别处」的入口。
  const backupDir = path.join(path.dirname(configFile), 'backups');

  return {
    root,
    home,
    platform,
    supportDir,
    configFile,
    runtimeFile,
    stateFile,
    backupDir,
    exampleFile: path.join(root, 'config.example.json'),
    artifactFile: path.join(root, 'build', 'SoulTouch.app', 'Contents', 'MacOS', 'SoulTouch'),
  };
}

/** 给 doctor 用：把工具会触碰的路径摊开，便于人核对是否还在支持目录内。 */
export function visiblePaths(p = resolvePaths()) {
  return [
    ['配置', p.configFile],
    ['备份目录', p.backupDir],
    ['运行时快照', p.runtimeFile],
    ['MRU 状态', p.stateFile],
    ['App 构建产物', p.artifactFile],
    ['默认配置模板', p.exampleFile],
  ];
}