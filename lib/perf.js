// Leitura ao vivo para a tela Desempenho. So leitura, sem PowerShell: CPU e
// memoria vem do proprio Node, processos do tasklist, GPU do nvidia-smi quando
// existe. O que nao puder ser lido volta como null e a tela diz "sem medicao".
// Funcoes de parse e conta sao puras e testadas em tests/server.test.js.
const os = require('os');
const { execFile } = require('child_process');

// Mesmos processos que o hardware-detect.ps1 usa para saber se o app esta aberto.
const APP_EXE = {
    davinci: /^resolve\.exe$/i,
    premiere: /^adobe premiere pro\.exe$/i,
    capcut: /^capcut\.exe$/i,
    obs: /^obs(64|32)\.exe$/i
};

function cpuSnapshot() {
    let idle = 0, total = 0;
    for (const c of os.cpus()) {
        for (const k of Object.keys(c.times)) total += c.times[k];
        idle += c.times.idle;
    }
    return { idle, total };
}

// Percentual de uso entre dois instantaneos; null se nao houve intervalo.
function cpuPercent(a, b) {
    const total = b.total - a.total;
    if (!(total > 0)) return null;
    return Math.max(0, Math.min(100, Math.round((1 - (b.idle - a.idle) / total) * 100)));
}

// tasklist /FO CSV /NH. A coluna de memoria muda de formato com o idioma
// ("12,345 K" ou "12.345 K"): so os digitos contam.
function parseTasklist(csv) {
    const out = [];
    for (const line of String(csv).split(/\r?\n/)) {
        const m = /^"([^"]+)","(\d+)","[^"]*","\d+","([^"]*)"/.exec(line.trim());
        if (!m) continue;
        const digits = m[3].replace(/\D/g, '');
        if (digits === '') continue;
        out.push({ name: m[1], memoryMB: Math.round(Number(digits) / 1024) });
    }
    return out;
}

// Junta processos de mesmo nome (um navegador tem dezenas) e separa os apps de video.
function summarize(procs) {
    const byName = new Map();
    for (const p of procs) byName.set(p.name, (byName.get(p.name) || 0) + p.memoryMB);
    const apps = {};
    for (const id of Object.keys(APP_EXE)) {
        let running = false, memoryMB = 0;
        for (const [name, mb] of byName) if (APP_EXE[id].test(name)) { running = true; memoryMB += mb; }
        apps[id] = { running, memoryMB };
    }
    const top = [...byName.entries()]
        .map(([name, memoryMB]) => ({ name: name.replace(/\.exe$/i, ''), memoryMB }))
        .sort((a, b) => b.memoryMB - a.memoryMB)
        .slice(0, 6);
    return { apps, top };
}

// "37, 2210, 8188, 54" do nvidia-smi -> numeros; null se nao for isso.
function parseNvidiaSmi(text) {
    const parts = String(text).trim().split(/\r?\n/)[0].split(',').map(s => s.trim());
    if (parts.length !== 4 || parts.some(s => !/^\d+(\.\d+)?$/.test(s))) return null;
    const n = parts.map(s => Math.round(Number(s)));
    return { util: n[0], memUsedMB: n[1], memTotalMB: n[2], tempC: n[3] };
}

function run(cmd, args, timeout) {
    return new Promise(resolve => {
        execFile(cmd, args, { timeout, windowsHide: true, maxBuffer: 2 * 1024 * 1024 }, (err, stdout) => resolve(err ? null : stdout));
    });
}

let last = cpuSnapshot();
let lastAt = Date.now();
let lastCpu = null;
let hasNvidia = true; // vira false na primeira falha e nao tenta de novo

async function readPerf() {
    const now = cpuSnapshot();
    if (Date.now() - lastAt >= 400) {
        lastCpu = cpuPercent(last, now);
        last = now;
        lastAt = Date.now();
    }
    const total = os.totalmem();
    const used = total - os.freemem();
    const [tl, smi] = await Promise.all([
        run('tasklist', ['/FO', 'CSV', '/NH'], 8000),
        hasNvidia ? run('nvidia-smi', ['--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu', '--format=csv,noheader,nounits'], 4000) : Promise.resolve(null)
    ]);
    if (hasNvidia && smi === null) hasNvidia = false;
    const gpu = smi === null ? null : parseNvidiaSmi(smi);
    const sum = tl === null ? { apps: null, top: null } : summarize(parseTasklist(tl));
    return {
        cpu: lastCpu,
        ram: { usedGB: Math.round(used / 1073741824 * 10) / 10, totalGB: Math.round(total / 1073741824 * 10) / 10, percent: Math.round(used / total * 100) },
        gpu,
        top: sum.top,
        apps: sum.apps
    };
}

// Demonstracao: valores de tests/fixtures/perf-demo.json com uma oscilacao
// suave, para a tela e o GIF terem movimento sem ler a maquina de verdade.
function demoPerf(base, t) {
    const wob = (amp, period, phase) => Math.sin(t / period + phase) * amp;
    const clamp = (n) => Math.max(1, Math.min(99, Math.round(n)));
    return {
        cpu: clamp(base.cpu + wob(9, 1700, 0)),
        ram: base.ram,
        gpu: base.gpu && Object.assign({}, base.gpu, { util: clamp(base.gpu.util + wob(12, 2300, 1)) }),
        top: base.top,
        apps: base.apps,
        demo: true
    };
}

module.exports = { APP_EXE, cpuPercent, parseTasklist, summarize, parseNvidiaSmi, readPerf, demoPerf };
