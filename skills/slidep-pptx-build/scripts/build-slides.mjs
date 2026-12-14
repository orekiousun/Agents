// slidep 批量构建脚本模板
//   node tooling/build-slides.mjs 1-25          # 顺序追加构建整份 deck
//   node tooling/build-slides.mjs 01-06 09      # 只追加指定页
//   node tooling/build-slides.mjs --replace 09 16   # 原地替换已有页（内部带 --page-index，0-based）
// 逐页 lint → upsert-dsl，任一页失败立即停止（避免半成品继续污染 pptx）
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

// ==== 按项目修改这两个常量 ====
const PROJ = 'C:/path/to/项目目录';                 // 必须含 assets/ 与 slides/
const PPTX = '项目名.pptx';
// ==============================

const NODE = process.execPath;
const SLIDEP = 'C:/Users/<user>/.workbuddy/binaries/node/versions/22.22.2-3/node_modules/@tencent/slidep/dist/index.js';

function expand(args) {
    const out = [];
    for (const a of args) {
        const m = String(a).match(/^(\d+)-(\d+)$/);
        if (m) { for (let i = +m[1]; i <= +m[2]; i++) out.push(i); }
        else out.push(Number(a));
    }
    return out;
}

// cwd 必须是 PROJ，否则 assets 路径解析失败
function run(cmd, dsl) {
    return spawnSync(NODE, [SLIDEP, cmd, PPTX, '--dsl-file', dsl], { cwd: PROJ, encoding: 'utf8' });
}

function lastJson(s) {
    const lines = (s || '').trim().split('\n').filter(Boolean);
    for (let i = lines.length - 1; i >= 0; i--) {
        try { return JSON.parse(lines[i]); } catch { }
    }
    return null;
}

// 关键：不要依赖 JSON.parse，DeprecationWarning 会污染最后一行
const okOut = (s) => /"ok"\s*:\s*true/.test(s || '');

// 默认 = 追加；--replace = 原地替换（必须带 --page-index，否则会追加成重复页，且无删页命令）
const argv = process.argv.slice(2);
const replaceMode = argv[0] === '--replace';
const list = expand(replaceMode ? argv.slice(1) : argv);
let failed = false;

for (const n of list) {
    const nn = String(n).padStart(2, '0');
    const dsl = `slides/${nn}.slide`;

    if (!fs.existsSync(path.join(PROJ, dsl))) {
        console.log(`PAGE ${nn} :: MISSING FILE`);
        failed = true; break;
    }

    const l = run('lint', dsl);
    const lj = lastJson(l.stdout);
    const lBadText = /文件不存在|加载图片失败/.test(l.stderr || '');
    const lDiag = lj && lj.diagnostics ? lj.diagnostics.length : 0;

    if (!okOut(l.stdout) || lDiag > 0 || lBadText) {
        console.log(`PAGE ${nn} :: LINT FAIL`);
        if (lBadText) console.log('  [asset] ' + (l.stderr || '').split('\n').find(x => /文件不存在|加载图片失败/.test(x)));
        if (lj && lj.diagnostics) console.log('  ' + JSON.stringify(lj.diagnostics).slice(0, 1200));
        if (!lj) console.log('  raw: ' + (l.stdout || '').slice(-600));
        failed = true; break;
    }

    const u = replaceMode
        ? spawnSync(NODE, [SLIDEP, 'upsert-dsl', PPTX, '--dsl-file', dsl, '--page-index', String(n - 1)], { cwd: PROJ, encoding: 'utf8' })
        : run('upsert-dsl', dsl);
    const uj = lastJson(u.stdout);
    const uBadText = /文件不存在|加载图片失败/.test(u.stderr || '');
    const uFail = uj && uj.failures ? uj.failures.length : 0;

    if (!okOut(u.stdout) || uFail > 0 || uBadText) {
        console.log(`PAGE ${nn} :: UPSERT FAIL`);
        if (uBadText) console.log('  [asset] ' + (u.stderr || '').split('\n').find(x => /文件不存在|加载图片失败/.test(x)));
        console.log('  stderr: ' + (u.stderr || '').slice(-600));
        console.log('  raw: ' + (u.stdout || '').slice(-800));
        console.log('  [hint] 若报 "presentation is not open"，重试一次即可');
        failed = true; break;
    }

    console.log(`PAGE ${nn} :: OK`);
}

console.log(failed ? 'BUILD_STOPPED' : `BUILD_DONE ${list.length}`);
