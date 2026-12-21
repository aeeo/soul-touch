#!/usr/bin/env node
/**
 * 构建 SoulTouch.app。
 *
 * SwiftPM 只产出裸可执行文件；菜单栏 App 需要稳定的 .app 路径与 Info.plist，
 * TCC 授权又和 bundle 路径/签名绑定，所以这里统一组装一次。
 */
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const distribution = process.argv.includes('--distribution');
const identity = process.env.SOULTOUCH_CODESIGN_IDENTITY || '-';
const notaryProfile = process.env.SOULTOUCH_NOTARY_PROFILE;

if (process.platform !== 'darwin') {
  console.log('soul-touch 是 macOS App，当前平台不支持构建');
  process.exit(distribution ? 1 : 0);
}

if (distribution && (identity === '-' || !notaryProfile)) {
  console.error('分发构建需要 SOULTOUCH_CODESIGN_IDENTITY（Developer ID Application）和 SOULTOUCH_NOTARY_PROFILE。');
  process.exit(1);
}

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const buildDir = distribution ? path.join(root, 'build', 'distribution') : path.join(root, 'build');
const appPath = path.join(buildDir, 'SoulTouch.app');
const contentsPath = path.join(appPath, 'Contents');
const macosPath = path.join(contentsPath, 'MacOS');
const resourcesPath = path.join(contentsPath, 'Resources');
const infoPlist = path.join(root, 'Resources', 'Info.plist');

execFileSync('swift', ['build', '-c', 'release', '--product', 'SoulTouch'], {
  cwd: root,
  stdio: 'inherit',
});

const binPath = execFileSync('swift', ['build', '-c', 'release', '--show-bin-path'], {
  cwd: root,
  encoding: 'utf8',
}).trim();
const binary = path.join(binPath, 'SoulTouch');
if (!fs.existsSync(binary)) {
  throw new Error(`找不到构建产物：${binary}`);
}

fs.rmSync(appPath, { recursive: true, force: true });
fs.mkdirSync(macosPath, { recursive: true });
fs.mkdirSync(resourcesPath, { recursive: true });
fs.copyFileSync(binary, path.join(macosPath, 'SoulTouch'));
fs.chmodSync(path.join(macosPath, 'SoulTouch'), 0o755);
fs.copyFileSync(infoPlist, path.join(contentsPath, 'Info.plist'));
// 图标源只提交 PNG（仓库守卫不接受 .icns 二进制），构建时用系统工具生成 icns。
const iconSource = path.join(root, 'Resources', 'SoulTouch-1024.png');
const iconTarget = path.join(resourcesPath, 'SoulTouch.icns');
if (fs.existsSync(iconSource)) {
  const iconset = path.join(root, 'build', 'SoulTouch.iconset');
  fs.rmSync(iconset, { recursive: true, force: true });
  fs.mkdirSync(iconset, { recursive: true });
  const variants = [
    [16, 16], [16, 32], [32, 32], [32, 64], [128, 128],
    [128, 256], [256, 256], [256, 512], [512, 512], [512, 1024],
  ];
  try {
    for (const [base, pixels] of variants) {
      const suffix = pixels === base ? '' : '@2x';
      execFileSync(
        'sips',
        ['-z', String(pixels), String(pixels), iconSource, '--out',
          path.join(iconset, `icon_${base}x${base}${suffix}.png`)],
        { stdio: 'ignore' },
      );
    }
    execFileSync('iconutil', ['-c', 'icns', iconset, '-o', iconTarget], { stdio: 'ignore' });
  } catch (error) {
    console.warn('图标生成失败，App 会使用系统默认图标：' + error.message);
  }
  fs.rmSync(iconset, { recursive: true, force: true });
} else if (fs.existsSync(path.join(root, 'Resources', 'SoulTouch.icns'))) {
  fs.copyFileSync(path.join(root, 'Resources', 'SoulTouch.icns'), iconTarget);
}
// 开发构建不应出现在启动台/Spotlight（否则会和安装版重复）。
fs.writeFileSync(path.join(root, 'build', '.metadata_never_index'), '');

const configExample = path.join(root, 'config.example.json');
if (fs.existsSync(configExample)) {
  fs.copyFileSync(configExample, path.join(resourcesPath, 'config.example.json'));
}
for (const name of ['StatusTemplate.png', 'StatusTemplate@2x.png']) {
  const source = path.join(root, 'Resources', name);
  if (fs.existsSync(source)) {
    fs.copyFileSync(source, path.join(resourcesPath, name));
  }
}

const signingArgs = distribution ? ['--options', 'runtime', '--timestamp'] : [];
execFileSync('codesign', ['--force', '--sign', identity, ...signingArgs, appPath], { stdio: 'inherit' });
execFileSync('codesign', ['--verify', '--strict', appPath], { stdio: 'inherit' });

if (distribution) {
  const developerID = 'anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists';
  execFileSync('codesign', ['--verify', '--test-requirement', developerID, appPath], { stdio: 'inherit' });
  const pending = path.join(buildDir, `SoulTouch-${process.pid}.pending.dmg`);
  const final = path.join(buildDir, 'SoulTouch.dmg');
  const staging = fs.mkdtempSync(path.join(buildDir, '.dmg-'));
  try {
    execFileSync('ditto', [appPath, path.join(staging, 'SoulTouch.app')]);
    execFileSync('hdiutil', ['create', '-srcfolder', staging, '-volname', 'SoulTouch', '-format', 'UDZO', pending], { stdio: 'inherit' });
    execFileSync('codesign', ['--force', '--sign', identity, '--timestamp', pending], { stdio: 'inherit' });
    const submission = execFileSync('xcrun', [
      'notarytool', 'submit', pending, '--keychain-profile', notaryProfile, '--wait', '--output-format', 'json',
    ], { encoding: 'utf8' });
    const { id, status } = JSON.parse(submission);
    if (status !== 'Accepted') throw new Error(`Apple 公证状态 ${status}（${id}）`);
    execFileSync('xcrun', ['stapler', 'staple', pending], { stdio: 'inherit' });
    execFileSync('xcrun', ['stapler', 'validate', pending], { stdio: 'inherit' });
    fs.renameSync(pending, final);
    console.log(`built ${final}`);
  } finally {
    fs.rmSync(pending, { force: true });
    fs.rmSync(staging, { recursive: true, force: true });
  }
  process.exit(0);
}

console.log(`built ${appPath}`);

// build/ 只是开发副本：Spotlight 由 .metadata_never_index 挡住，但 Launchpad/Finder
// 的图标来自 LaunchServices 注册，需要显式注销，否则每个 worktree 都会多一个图标。
// 签名改写了 bundle，LaunchServices 会在之后几秒异步重扫并可能把它重新登记；
// 所以在 0 / 2 / 5 秒各注销一次，等重扫落定后收尾。
const lsregister = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister';
if (fs.existsSync(lsregister)) {
  let removed = false;
  let lastError = '';
  for (const delay of [0, 2000, 3000]) {
    if (delay > 0) {
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, delay);
    }
    const unregister = spawnSync(lsregister, ['-u', appPath], { stdio: 'ignore' });
    if (!unregister.error && unregister.status === 0) {
      removed = true;
    } else {
      lastError = unregister.error?.message || `lsregister 退出码 ${unregister.status}`;
    }
  }
  if (!removed) {
    console.warn(`LaunchServices 注销失败（不影响构建）：${lastError}`);
  }
}
