#!/usr/bin/env node
/**
 * uninstall.mjs 的目标校验回归。
 *
 * 三类夹具：错 bundle id、真 SoulTouch 副本、缺 Info.plist。
 * 全部走 --dry-run：不 pkill、不执行包内二进制、不 tccutil、不 lsregister、
 * 不删除任何文件；bundle id 直接 import 脚本里的同一个常量，不另抄字面量。
 */
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

import { BUNDLE_ID } from './uninstall.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT = path.join(here, 'uninstall.mjs');
const skip = process.platform === 'darwin' ? false : '仅 macOS 有 Info.plist 与 plutil';

function writePlist(file, bundleId) {
  const identifier = bundleId === null
    ? ''
    : `  <key>CFBundleIdentifier</key>\n  <string>${bundleId}</string>\n`;
  fs.writeFileSync(
    file,
    `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
${identifier}  <key>CFBundleExecutable</key>
  <string>SoulTouch</string>
</dict>
</plist>
`,
  );
}

/** 临时 .app 夹具；返回真实路径（脚本会 realpath，/var → /private/var）。 */
function createFixture(t, { bundleId = BUNDLE_ID, plist = true } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'soultouch-uninstall-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const app = path.join(root, 'SoulTouch.app');
  fs.mkdirSync(path.join(app, 'Contents'), { recursive: true });
  if (plist) writePlist(path.join(app, 'Contents', 'Info.plist'), bundleId);
  return { app, canonical: fs.realpathSync(app) };
}

function run(args) {
  return spawnSync(process.execPath, [SCRIPT, ...args], {
    encoding: 'utf8',
    timeout: 20_000,
  });
}

test('错 bundle id：exit 2、打印实际 id、目录与文件原样保留', { skip }, (t) => {
  const { app, canonical } = createFixture(t, { bundleId: 'com.example.NotSoulTouch' });
  const result = run(['--dry-run', '--app', app]);

  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stderr, /这不是 SoulTouch（读到 com\.example\.NotSoulTouch），已中止/);
  assert.doesNotMatch(result.stderr, /加 --help/);
  // 校验在 buildPlan 里、格式化计划之前：stdout 必须为空，六步一步都没打印。
  assert.equal(result.stdout, '');
  assert.ok(fs.existsSync(path.join(canonical, 'Contents', 'Info.plist')));
});

test('真 SoulTouch 副本：--dry-run 六步输出与现状一致', { skip }, (t) => {
  const { app, canonical } = createFixture(t);
  const result = run(['--dry-run', '--app', app]);

  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout.split('\n')[0], '卸载计划（--dry-run，不会改动任何东西）');
  assert.ok(result.stdout.includes(`  目标 App：${canonical}\n`));
  assert.ok(result.stdout.includes(`  bundle id：${BUNDLE_ID}\n`));
  assert.match(result.stdout, /  进程：(\d+(, \d+)*|未运行)\n/);
  assert.ok(result.stdout.includes('  [1/6] 退出 SoulTouch：pkill -x SoulTouch（最多等 3 秒）'));
  assert.ok(result.stdout.includes(
    `  [2/6] 注销登录项：${path.join(canonical, 'Contents', 'MacOS', 'SoulTouch')} --uninstall-login-item`,
  ));
  assert.ok(result.stdout.includes(
    `  [3/6] 重置 TCC：tccutil reset Accessibility ${BUNDLE_ID}；tccutil reset ScreenCapture ${BUNDLE_ID}`,
  ));
  assert.ok(result.stdout.includes('  [4/6] 注销 LaunchServices：'));
  assert.ok(result.stdout.includes(` -u ${canonical}\n`));
  assert.ok(result.stdout.includes(`  [5/6] 删除 App：${canonical}`));
  assert.ok(result.stdout.includes('  [6/6] 保留支持目录：'));
  assert.ok(result.stdout.endsWith('以上只是计划，未执行任何步骤；去掉 --dry-run 后执行。\n'));

  const positions = [1, 2, 3, 4, 5, 6].map((step) => result.stdout.indexOf(`[${step}/6]`));
  assert.ok(positions.every((position, index) => position > 0 && (index === 0 || position > positions[index - 1])));
  assert.ok(fs.existsSync(canonical));
});

test('缺 Info.plist：exit 2、目录仍在', { skip }, (t) => {
  const { app, canonical } = createFixture(t, { plist: false });
  const result = run(['--dry-run', '--app', app]);

  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stderr, /缺少 Info\.plist/);
  assert.equal(result.stdout, '');
  assert.ok(fs.existsSync(canonical));
});

test('Info.plist 里读不到 CFBundleIdentifier：exit 2、目录仍在', { skip }, (t) => {
  const { app, canonical } = createFixture(t, { bundleId: null });
  const result = run(['--dry-run', '--app', app]);

  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stderr, /读不到 .*CFBundleIdentifier/);
  assert.equal(result.stdout, '');
  assert.ok(fs.existsSync(canonical));
});