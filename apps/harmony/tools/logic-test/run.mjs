// 鸿蒙核心逻辑回归测试运行器：
// 1) 把 app-harmony/entry/src/main/ets 下的纯逻辑模块（common/model/net/engine/tts 音色+签名）复制为 .ts
// 2) 将 @kit.* 导入替换为 kits/ 下的 Node 模拟实现（http / util / fileIo / crypto ...）
// 3) 用 TypeScript 做类型检查（tsc --noEmit）
// 4) 用 esbuild 打包并运行 src/test.ts
//
// 用法：node run.mjs        （先在 tools/logic-test 下 npm install）

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import { build } from 'esbuild';

const here = path.dirname(fileURLToPath(import.meta.url));
const etsRoot = path.resolve(here, '../../entry/src/main/ets');
const buildDir = path.join(here, 'build');

const KIT_MAP = {
  '@kit.NetworkKit': 'network',
  '@kit.ArkTS': 'arkts',
  '@kit.CoreFileKit': 'corefile',
  '@kit.ArkUI': 'arkui',
  '@kit.BasicServicesKit': 'basic',
  '@kit.CryptoArchitectureKit': 'crypto',
  '@kit.MediaKit': 'media',
  '@kit.CoreSpeechKit': 'speech',
  '@kit.AbilityKit': 'ability',
  '@kit.PerformanceAnalysisKit': 'hilog'
};

const COPY_DIRS = ['common', 'model', 'net', 'engine', 'tts'];
// 依赖 ArkUI 运行时 / 音频播放器的文件不参与 Node 侧测试
const SKIP_FILES = new Set(['tts/TtsPlayer.ets']);
// ArkTS 专有全局（仅声明类型）
const GLOBALS_DTS = `
declare const AppStorage: {
  setOrCreate<T>(key: string, value: T): void;
  get<T>(key: string): T | undefined;
  set<T>(key: string, value: T): void;
};
`;

fs.rmSync(buildDir, { recursive: true, force: true });
fs.mkdirSync(path.join(buildDir, '__kit'), { recursive: true });

let copied = 0;
for (const dir of COPY_DIRS) {
  const srcDir = path.join(etsRoot, dir);
  if (!fs.existsSync(srcDir)) continue;
  fs.mkdirSync(path.join(buildDir, dir), { recursive: true });
  for (const name of fs.readdirSync(srcDir)) {
    if (!name.endsWith('.ets')) continue;
    const rel = dir + '/' + name;
    if (SKIP_FILES.has(rel)) continue;
    let code = fs.readFileSync(path.join(srcDir, name), 'utf8');
    for (const [kit, mock] of Object.entries(KIT_MAP)) {
      code = code.split(`'${kit}'`).join(`'../__kit/${mock}'`);
    }
    fs.writeFileSync(path.join(buildDir, dir, name.replace(/\.ets$/, '.ts')), code, 'utf8');
    copied++;
  }
}

for (const kit of fs.readdirSync(path.join(here, 'kits'))) {
  if (!kit.endsWith('.ts')) continue;
  fs.copyFileSync(path.join(here, 'kits', kit), path.join(buildDir, '__kit', kit));
}
fs.copyFileSync(path.join(here, 'src', 'test.ts'), path.join(buildDir, 'test.ts'));
fs.writeFileSync(path.join(buildDir, 'globals.d.ts'), GLOBALS_DTS, 'utf8');
fs.writeFileSync(path.join(buildDir, 'tsconfig.json'), JSON.stringify({
  compilerOptions: {
    target: 'ES2020',
    module: 'ESNext',
    moduleResolution: 'node',
    lib: ['ES2020', 'DOM'],
    strict: false,
    noImplicitAny: false,
    skipLibCheck: true,
    noEmit: true,
    types: []
  },
  include: ['**/*.ts']
}, null, 2), 'utf8');

console.log('copied logic modules: ' + copied);

// tsc 类型检查
let tscOk = true;
try {
  const tsc = path.join(here, 'node_modules', 'typescript', 'bin', 'tsc');
  execFileSync(process.execPath, [tsc, '-p', path.join(buildDir, 'tsconfig.json'), '--noEmit'], { stdio: 'inherit', cwd: here });
  console.log('tsc: OK');
} catch (e) {
  tscOk = false;
  console.log('tsc: FAILED');
}

// 打包并运行
const outfile = path.join(buildDir, 'out.mjs');
await build({
  entryPoints: [path.join(buildDir, 'test.ts')],
  bundle: true,
  format: 'esm',
  platform: 'node',
  target: 'node20',
  outfile,
  logLevel: 'error'
});

let testOk = true;
try {
  const mod = await import(pathToFileURL(outfile).href + '?t=' + Date.now());
  await mod.runTests();
} catch (e) {
  testOk = false;
  console.log('test run failed: ' + (e && e.stack ? e.stack : e));
}

if (!tscOk || !testOk) {
  process.exit(1);
}
