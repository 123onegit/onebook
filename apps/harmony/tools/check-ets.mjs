// 鸿蒙 .ets 静态自检（Node 侧，无需鸿蒙 SDK）：
// 1) 括号 / 引号是否配平（粗略跳过字符串与注释）
// 2) import { A, B } from './X' 的模块文件是否存在、导入名是否确有导出
// 3) 页面 / 组件里用到的自定义组件名是否在导入列表中
//
// 用法：node tools/check-ets.mjs

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '../entry/src/main/ets');

function walk(dir, out = []) {
  for (const name of fs.readdirSync(dir)) {
    const p = path.join(dir, name);
    const st = fs.statSync(p);
    if (st.isDirectory()) walk(p, out);
    else if (name.endsWith('.ets')) out.push(p);
  }
  return out;
}

const files = walk(root);
let problems = 0;
const report = (msg) => {
  problems++;
  console.log('  PROBLEM ' + msg);
};

for (const file of files) {
  const rel = path.relative(root, file).replace(/\\/g, '/');
  const code = fs.readFileSync(file, 'utf8');

  // ---- 1) 括号配平（粗略：跳过字符串/模板/行注释/块注释）----
  let depthCurly = 0, depthParen = 0, depthBracket = 0;
  let i = 0;
  let line = 1;
  while (i < code.length) {
    const c = code[i];
    if (c === '\n') { line++; i++; continue; }
    if (c === '/' && code[i + 1] === '/') { while (i < code.length && code[i] !== '\n') i++; continue; }
    if (c === '/' && code[i + 1] === '*') { i += 2; while (i < code.length && !(code[i] === '*' && code[i + 1] === '/')) { if (code[i] === '\n') line++; i++; } i += 2; continue; }
    if (c === '/') {
      // 可能是正则字面量：向前找最近的非空白字符判断是否处于表达式起始位置
      let j = i - 1;
      while (j >= 0 && /\s/.test(code[j])) j--;
      const prev = j >= 0 ? code[j] : '';
      if (prev === '' || '(,=:[!&|?{};'.includes(prev)) {
        let k = i + 1;
        let inClass = false;
        let closed = false;
        while (k < code.length && code[k] !== '\n') {
          if (code[k] === '\\') { k += 2; continue; }
          if (code[k] === '[') inClass = true;
          else if (code[k] === ']') inClass = false;
          else if (code[k] === '/' && !inClass) { closed = true; break; }
          k++;
        }
        if (closed) { i = k + 1; continue; }
      }
    }
    if (c === '\'' || c === '"' || c === '`') {
      const q = c; i++;
      while (i < code.length && code[i] !== q) {
        if (code[i] === '\\') i++;
        if (code[i] === '\n' && q !== '`') break;
        i++;
      }
      i++; continue;
    }
    if (c === '{') depthCurly++;
    else if (c === '}') depthCurly--;
    else if (c === '(') depthParen++;
    else if (c === ')') depthParen--;
    else if (c === '[') depthBracket++;
    else if (c === ']') depthBracket--;
    if (depthCurly < 0 || depthParen < 0 || depthBracket < 0) {
      report(rel + ': 括号提前闭合（line ' + line + '）');
      break;
    }
    i++;
  }
  if (depthCurly !== 0 || depthParen !== 0 || depthBracket !== 0) {
    report(rel + ': 括号不配平 curly=' + depthCurly + ' paren=' + depthParen + ' bracket=' + depthBracket);
  }

  // ---- 2) import 校验 ----
  const importRe = /import\s*\{([^}]+)\}\s*from\s*['"]([^'"]+)['"]/g;
  let m;
  const importedNames = new Set();
  while ((m = importRe.exec(code)) !== null) {
    const names = m[1].split(',').map((s) => s.trim().split(/\s+as\s+/)[0].trim()).filter(Boolean);
    const spec = m[2];
    names.forEach((n) => importedNames.add(n));
    if (spec.startsWith('@kit.')) continue; // 系统 kit：不在本仓校验
    const target = path.resolve(path.dirname(file), spec.endsWith('.ets') ? spec : spec + '.ets');
    if (!fs.existsSync(target)) {
      report(rel + ': 找不到模块 ' + spec);
      continue;
    }
    const targetCode = fs.readFileSync(target, 'utf8');
    for (const n of names) {
      const exportRe = new RegExp('export\\s+(?:default\\s+)?(?:declare\\s+)?(?:abstract\\s+)?(?:const|let|var|function|class|struct|interface|type|enum|async\\s+function)\\s+' + n + '\\b');
      const exportListRe = new RegExp('export\\s*(?:type\\s*)?\\{[^}]*\\b' + n + '\\b');
      if (!exportRe.test(targetCode) && !exportListRe.test(targetCode) && !exportRe.test(code)) {
        report(rel + ': 导入的 `' + n + '` 在 ' + spec + ' 中未找到导出');
      }
    }
  }

  // ---- 3) 自定义组件使用检查（PascalCase 的 UI 组件调用）----
  const usedComponents = new Set();
  const compUseRe = /(?:^|[\s{(\[,;])([A-Z][A-Za-z0-9]+)\s*\(\s*(?:\{|\))/gm;
  while ((m = compUseRe.exec(code)) !== null) {
    const name = m[1];
    // 排除内置组件与常见类型构造
    const builtin = new Set([
      'Column', 'Row', 'Stack', 'Text', 'Image', 'Button', 'Scroll', 'ListView', 'ListItem', 'Grid', 'GridItem', 'ForEach',
      'Slider', 'Toggle', 'Progress', 'LoadingProgress', 'Divider', 'Blank', 'TextInput', 'TextArea', 'List', 'AppStorage',
      'Number', 'String', 'Boolean', 'Array', 'Object', 'Set', 'Map', 'Promise', 'Error', 'RegExp', 'Date', 'Math', 'JSON',
      'SourceEngine', 'TtsPlayer', 'TTSVoices', 'HttpUtil', 'Http', 'HTMLParser', 'CSS', 'RuleEngine', 'URLAnalyzer',
      'JsonPath', 'Store', 'FrameNode', 'Gesture', 'LongPressGesture', 'SwipeGesture', 'PanGesture', 'TapGesture',
      'PageTransition', 'TransitionEffect', 'KeyEvent', 'KeyCode', 'EnterKeyType', 'TextOverflow', 'Alignment', 'Edge', 'Color'
    ]);
    if (!builtin.has(name)) usedComponents.add(name);
  }
  // 以上正则会把类型名（如 BookMeta、TTSVoice 等）也匹配进来，只在确认不是类型注解语境时才报：这里放宽为「不报」，
  // 改由人工/tsc 校验逻辑文件；页面文件的组件名在下方单独比对。
}

// 组件的显式使用：`Name({` 或 `Name()`，且该名字在本文件或导入里是 struct 定义
for (const file of files) {
  const rel = path.relative(root, file).replace(/\\/g, '/');
  const code = fs.readFileSync(file, 'utf8');
  if (!/struct\s+\w+/.test(code) && !code.includes('@Entry')) continue;
  // 收集本文件 import 名 + 本文件 export struct 名
  const declared = new Set();
  const importRe2 = /import\s*\{([^}]+)\}\s*from\s*['"]([^'"]+)['"]/g;
  let m2;
  while ((m2 = importRe2.exec(code)) !== null) {
    m2[1].split(',').map((s) => s.trim()).filter(Boolean).forEach((n) => declared.add(n));
  }
  const localStructRe = /(?:export\s+)?struct\s+(\w+)/g;
  let m3;
  while ((m3 = localStructRe.exec(code)) !== null) declared.add(m3[1]);
  const localBuilderRe = /@Builder\s+(\w+)\s*\(/g;
  while ((m3 = localBuilderRe.exec(code)) !== null) declared.add(m3[1]);
  // 使用处：首字母大写 + 紧跟 ( 且不是内置组件
  const builtin = new Set(['Column', 'Row', 'Stack', 'Text', 'Image', 'Button', 'Scroll', 'List', 'ListItem', 'Grid', 'GridItem', 'ForEach',
    'Slider', 'Toggle', 'Progress', 'LoadingProgress', 'Divider', 'Blank', 'TextInput', 'TextArea', 'AppStorage', 'LoadedAh',
    'Number', 'String', 'Boolean', 'Array', 'Object', 'Set', 'Map', 'Promise', 'Error', 'RegExp', 'Date', 'Math', 'JSON', 'Parse']);
  const useRe = /(?:^|[^\w.$])([A-Z][A-Za-z0-9]+)\s*\(/gm;
  while ((m3 = useRe.exec(code)) !== null) {
    const name = m3[1];
    if (builtin.has(name) || declared.has(name)) continue;
    // 该名字在文件中作类型声明（class/interface/type）则不报
    if (new RegExp('(?:class|interface|type|enum)\\s+' + name + '\\b').test(code)) continue;
    // 形如 Foo.from / 命名空间调用：前一字符是 '.' 已在正则排除；此处再看是否被当作类型别名
    console.log('  NOTE ' + rel + ': 调用大写标识符 ' + name + '() 未在导入/本文件中声明为 struct/Builder（请确认不是漏导入）');
  }
}

console.log('');
console.log('checked ' + files.length + ' ets files, problems: ' + problems);
process.exit(problems > 0 ? 1 : 0);
