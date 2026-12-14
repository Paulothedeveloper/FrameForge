// Teste da validacao de Host/Origin (funcao pura) e do leitor de eventos da
// pagina. Nao inicia o servidor nem roda PowerShell.
// Uso: node tests/server.test.js  (sai com codigo 1 se algo falhar)
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const { checkRequest } = require('../lib/request-guard');

const PORT = 3000;
let fails = 0;
function check(name, fn) {
    try { fn(); console.log('PASS  ' + name); }
    catch (e) { fails++; console.log('FAIL  ' + name + ' -> ' + e.message); }
}
const allowed = (r) => checkRequest(r, PORT).ok === true;
const local = 'http://localhost:3000';

check('GET da propria pagina (sem Origin) passa', () => {
    assert.ok(allowed({ method: 'GET', host: 'localhost:3000' }));
    assert.ok(allowed({ method: 'GET', host: '127.0.0.1:3000' }));
});
check('POST da pagina (Origin exata + X-FrameForge) passa', () => {
    assert.ok(allowed({ method: 'POST', host: 'localhost:3000', origin: local, marker: '1' }));
    assert.ok(allowed({ method: 'POST', host: '127.0.0.1:3000', origin: 'http://127.0.0.1:3000', marker: '1' }));
});
check('POST sem Origin e recusado (curl, outro programa, formulario antigo)', () => {
    const r = checkRequest({ method: 'POST', host: 'localhost:3000', marker: '1' }, PORT);
    assert.strictEqual(r.ok, false);
    assert.strictEqual(r.status, 403);
});
check('POST sem o cabecalho X-FrameForge e recusado', () => {
    assert.ok(!allowed({ method: 'POST', host: 'localhost:3000', origin: local }));
    assert.ok(!allowed({ method: 'POST', host: 'localhost:3000', origin: local, marker: '0' }));
});
check('Origin de outro site e recusada, inclusive em GET', () => {
    assert.ok(!allowed({ method: 'POST', host: 'localhost:3000', origin: 'https://evil.example', marker: '1' }));
    assert.ok(!allowed({ method: 'GET', host: 'localhost:3000', origin: 'https://evil.example' }));
});
check('Origin parecida mas nao exata e recusada', () => {
    for (const origin of [
        'http://localhost:3001', 'http://localhost', 'https://localhost:3000',
        'http://localhost:3000.evil.example', 'http://evil.localhost:3000',
        'http://127.0.0.1:30000', 'null', 'http://localhost:3000/'
    ]) {
        assert.ok(!allowed({ method: 'POST', host: 'localhost:3000', origin, marker: '1' }), origin);
    }
});
check('Origin de um nome local e Host de outro e recusado', () => {
    assert.ok(!allowed({ method: 'POST', host: '127.0.0.1:3000', origin: local, marker: '1' }));
});
check('Host que nao e localhost/127.0.0.1 na porta certa e recusado (DNS rebinding, rede)', () => {
    for (const host of ['evil.example:3000', '192.168.0.10:3000', 'localhost:3001', 'localhost', '', undefined, 'localhost:3000.evil.example', '0.0.0.0:3000']) {
        assert.ok(!allowed({ method: 'GET', host }), String(host));
    }
});
check('Outros metodos (OPTIONS de preflight, PUT, DELETE) seguem a regra do POST', () => {
    assert.ok(!allowed({ method: 'OPTIONS', host: 'localhost:3000', origin: 'https://evil.example' }));
    assert.ok(!allowed({ method: 'PUT', host: 'localhost:3000' }));
    assert.ok(!allowed({ method: 'DELETE', host: 'localhost:3000', origin: local }));
});
check('porta diferente da configurada muda a lista inteira', () => {
    assert.ok(checkRequest({ method: 'GET', host: 'localhost:4000' }, 4000).ok);
    assert.ok(!checkRequest({ method: 'GET', host: 'localhost:3000' }, 4000).ok);
});

// --- Historico: o que /undo aceita e como o diario vira texto ---
const { viewEntry, viewRuns, parseUndoRequest } = require('../lib/journal-view');
const NAMES = ['000001-20261120-101500.json', '000002-20261121-183000.json'];

check('/undo sem corpo desfaz tudo; com nome listado, uma execucao; com indice, um item', () => {
    assert.deepStrictEqual(parseUndoRequest({}, NAMES), { ok: true, args: [] });
    assert.deepStrictEqual(parseUndoRequest(undefined, NAMES), { ok: true, args: [] });
    assert.deepStrictEqual(parseUndoRequest({ journal: NAMES[1] }, NAMES), { ok: true, journal: NAMES[1], args: [] });
    assert.deepStrictEqual(parseUndoRequest({ journal: NAMES[0], index: 3 }, NAMES), { ok: true, journal: NAMES[0], args: ['-Entry', '3'] });
});
check('/undo recusa nome fora da pasta, caminho, indice torto e campo estranho (nunca vira "desfazer tudo")', () => {
    for (const body of [
        { journal: '000009-20261121-183000.json' },             // formato certo, mas nao esta na pasta
        { journal: '..\\..\\evil.json' }, { journal: 'C:\\x\\000001-20261120-101500.json' },
        { journal: '000001-20261120-101500.json -Module x' }, { journal: 1 }, { journal: null },
        { journal: NAMES[0], index: '1' }, { journal: NAMES[0], index: -1 }, { journal: NAMES[0], index: 1.5 },
        { journal: NAMES[0], index: 1e9 }, { journal: NAMES[0], index: null },
        { index: 0 }, { journal: NAMES[0], module: 'registry' }, { all: true }, [NAMES[0]]
    ]) {
        assert.strictEqual(parseUndoRequest(body, NAMES).ok, false, JSON.stringify(body));
    }
});
check('entrada do diario vira titulo, antes e depois legiveis', () => {
    const reg = viewEntry({ module: 'registry', type: 'reg', target: 'HKCU:\\Control Panel\\Desktop\\MenuShowDelay', name: 'MenuShowDelay', before: { exists: true, kind: 'String', value: '400' }, after: { exists: true, kind: 'String', value: '0' }, reversible: true }, 0);
    assert.deepStrictEqual([reg.title, reg.from, reg.to, reg.undo, reg.state], ['Atraso do menu', '400 ms', '0 ms', 'auto', 'pendente']);
    const novo = viewEntry({ type: 'reg', target: 'HKLM:\\X\\AllowTelemetry', before: { exists: false }, after: { exists: true, kind: 'DWord', value: 0 }, undone: true }, 1);
    assert.deepStrictEqual([novo.title, novo.from, novo.state], ['Telemetria do Windows', 'não existia', 'desfeito']);
    const svc = viewEntry({ type: 'service', target: 'DiagTrack', before: { startType: 'Automatic', delayedAutostart: 1 }, after: { startType: 'Disabled' } }, 2);
    assert.deepStrictEqual([svc.title, svc.from, svc.to], ['Serviço DiagTrack', 'Automático (início atrasado)', 'Desativado']);
    const pw = viewEntry({ type: 'power', target: 'VIDEOIDLE', before: { ac: 600 }, after: { ac: 0 } }, 3);
    assert.deepStrictEqual([pw.from, pw.to], ['10 min', 'nunca']);
    const plan = viewEntry({ type: 'powerscheme', target: '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c', before: '381b4222-f694-41f0-9685-ff5bb260df2e', after: '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }, 4);
    assert.deepStrictEqual([plan.from, plan.to], ['Equilibrado', 'Alto desempenho']);
});
check('limpeza e tipo desconhecido aparecem como sem volta; falha aparece como falha', () => {
    const clean = viewEntry({ type: 'manual', target: 'Arquivos temporarios', reversible: false, manual: 'Arquivos apagados nao voltam.' }, 0);
    assert.deepStrictEqual([clean.undo, clean.state, clean.note], ['manual', 'semvolta', 'Arquivos apagados nao voltam.']);
    assert.strictEqual(viewEntry({ type: 'coisa-nova', target: 'x' }, 0).undo, 'manual');
    assert.strictEqual(viewEntry(null, 0).undo, 'manual');
    const bad = viewEntry({ type: 'service', target: 'Fax', before: { startType: 'Manual' }, after: { startType: 'Disabled' }, failed: true, error: 'acesso negado' }, 0);
    assert.deepStrictEqual([bad.state, bad.note], ['falhou', 'acesso negado']);
});
check('execucoes vem da mais nova para a mais antiga e item antigo do mesmo alvo fica bloqueado', () => {
    const entry = (value) => ({ type: 'reg', target: 'HKCU:\\K\\A', name: 'A', before: { exists: true, kind: 'DWord', value: value - 1 }, after: { exists: true, kind: 'DWord', value } });
    const runs = viewRuns([
        { name: NAMES[0], doc: { entries: [entry(2), { type: 'reg', target: 'HKCU:\\K\\B', before: { exists: false }, after: { exists: true, kind: 'DWord', value: 1 } }] } },
        { name: NAMES[1], doc: { entries: [entry(3), entry(4)] } },
        { name: 'lixo.json', doc: {} },
        { name: '000003-20261122-090000.json', doc: null }
    ]);
    assert.deepStrictEqual(runs.map(r => r.seq), [3, 2, 1]);
    assert.strictEqual(runs[0].unreadable, true);
    assert.strictEqual(runs[1].when, '21/11/2026 18:30');
    assert.strictEqual(runs[1].entries[1].blockedBy, undefined);
    assert.strictEqual(runs[1].entries[0].blockedBy, 'item mais novo desta execução');
    assert.strictEqual(runs[2].entries[0].blockedBy, 'execução 2');
    assert.strictEqual(runs[2].entries[1].blockedBy, undefined);
    assert.strictEqual(runs[2].pending, 2);
});

// --- Desempenho: leitura ao vivo ---
const perf = require('../lib/perf');
check('tasklist em pt-BR e en-US vira nome e MB; linha torta e ignorada', () => {
    const csv = '"Resolve.exe","1234","Console","1","1.234.567 K"\r\n"node.exe","55","Console","1","12,288 K"\r\nlixo sem aspas\r\n"obs64.exe","9","Console","1","N/D"\r\n';
    const p = perf.parseTasklist(csv);
    assert.deepStrictEqual(p.map(x => x.name), ['Resolve.exe', 'node.exe']);
    assert.deepStrictEqual(p.map(x => x.memoryMB), [1206, 12]);
});
check('processos de mesmo nome somam; apps de video aparecem como abertos; top vem ordenado e sem .exe', () => {
    const s = perf.summarize([
        { name: 'Resolve.exe', memoryMB: 4000 }, { name: 'obs64.exe', memoryMB: 300 }, { name: 'obs64.exe', memoryMB: 200 },
        { name: 'chrome.exe', memoryMB: 900 }, { name: 'chrome.exe', memoryMB: 900 }
    ]);
    assert.deepStrictEqual(s.apps.obs, { running: true, memoryMB: 500 });
    assert.deepStrictEqual(s.apps.capcut, { running: false, memoryMB: 0 });
    assert.deepStrictEqual(s.top.map(x => x.name), ['Resolve', 'chrome', 'obs64']);
    assert.strictEqual(s.top[1].memoryMB, 1800);
});
check('CPU: percentual entre instantaneos; sem intervalo vira null; nvidia-smi torto vira null', () => {
    assert.strictEqual(perf.cpuPercent({ idle: 100, total: 200 }, { idle: 150, total: 300 }), 50);
    assert.strictEqual(perf.cpuPercent({ idle: 1, total: 1 }, { idle: 1, total: 1 }), null);
    assert.deepStrictEqual(perf.parseNvidiaSmi('37, 2210, 8188, 54\n'), { util: 37, memUsedMB: 2210, memTotalMB: 8188, tempC: 54 });
    assert.strictEqual(perf.parseNvidiaSmi('36, 1954, 8188, 59.82').tempC, 60);
    assert.strictEqual(perf.parseNvidiaSmi('N/A, 1, 2, 3'), null);
    assert.strictEqual(perf.parseNvidiaSmi(''), null);
});

// --- pagina ---
const html = fs.readFileSync(path.join(__dirname, '..', 'index.html'), 'utf8');

check('pagina envia X-FrameForge em todos os POST e usa URL relativa', () => {
    const posts = html.match(/fetch\([^)]*method: 'POST'[^)]*\)/gs) || [];
    assert.strictEqual(posts.length, 12, 'esperava 12 POST, achei ' + posts.length);
    posts.forEach(p => assert.ok(/'X-FrameForge': '1'/.test(p) || /FF_HEADERS/.test(p), p));
    assert.ok(!/fetch\('http/.test(html), 'fetch com URL absoluta');
});

check('leitor de eventos junta linha cortada entre leituras e nao quebra UTF-8', () => {
    const m = html.match(/\/\/ <sse-reader>([\s\S]*?)\/\/ <\/sse-reader>/);
    assert.ok(m, 'bloco sse-reader nao encontrado na pagina');
    const createSseReader = new Function(m[1] + '\nreturn createSseReader;')();
    const events = [];
    const reader = createSseReader(e => events.push(e));
    const bytes = Buffer.from('data: {"status":"Otimização"}\n\ndata: {"progress":50}\n\ndata: {"complete":true}\n\n', 'utf8');
    // Corta no meio do JSON, no meio do caractere "ç" (2 bytes) e no meio do "data:".
    const cuts = [9, bytes.indexOf(0xc3) + 1, bytes.indexOf('data: {"progress"') + 3, bytes.length];
    let start = 0;
    for (const end of cuts) { reader.push(new Uint8Array(bytes.subarray(start, end))); start = end; }
    reader.end();
    assert.deepStrictEqual(events, [{ status: 'Otimização' }, { progress: 50 }, { complete: true }]);
});

check('leitor de eventos entrega o ultimo evento mesmo sem quebra de linha final', () => {
    const m = html.match(/\/\/ <sse-reader>([\s\S]*?)\/\/ <\/sse-reader>/);
    assert.ok(m, 'bloco sse-reader nao encontrado na pagina');
    const createSseReader = new Function(m[1] + '\nreturn createSseReader;')();
    const events = [];
    const reader = createSseReader(e => events.push(e));
    reader.push(new Uint8Array(Buffer.from('data: {"complete":true}', 'utf8')));
    reader.end();
    assert.deepStrictEqual(events, [{ complete: true }]);
});

check('diagnostico: rota GET /diagnostics existe, fixture demo valida e diagnostics.ps1 e 100% somente leitura', () => {
    const srv = fs.readFileSync(path.join(__dirname, '..', 'server.js'), 'utf8');
    assert.ok(/app\.get\('\/diagnostics'/.test(srv), 'rota GET /diagnostics ausente em server.js');
    const ps = fs.readFileSync(path.join(__dirname, '..', 'lib', 'diagnostics.ps1'), 'utf8');
    assert.ok(!/\b(Set-ItemProperty|New-ItemProperty|Remove-Item|Remove-ItemProperty|Set-Service|Stop-Service|Disable-ScheduledTask|Register-ScheduledTask|powercfg|bcdedit|netsh|DISM)\b/i.test(ps), 'diagnostics.ps1 contem comando de alteracao');
    const demo = JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures', 'diagnostics-demo.json'), 'utf8'));
    assert.ok(demo.system && Array.isArray(demo.volumes) && demo.volumes.length >= 2);
    assert.ok(Array.isArray(demo.physicalDisks) && Array.isArray(demo.findings));
    assert.ok(demo.storageAudit && typeof demo.storageAudit.reclaimableGB === 'number' && Array.isArray(demo.storageAudit.caches));
    assert.ok(demo.ramAudit && typeof demo.ramAudit.installedGB === 'number' && Array.isArray(demo.ramAudit.sticks) && typeof demo.ramAudit.mismatchedSticks === 'boolean');
    assert.ok(demo.bottleneckAudit && Array.isArray(demo.bottleneckAudit.topCpuProcesses) && Array.isArray(demo.bottleneckAudit.topBottlenecks));
    assert.ok(demo.securityAudit && Array.isArray(demo.securityAudit.suspiciousProcesses) && Array.isArray(demo.securityAudit.suspiciousPersistence));
    assert.ok(demo.windowsConfig && demo.windowsConfig.gpu && demo.windowsConfig.flags && Array.isArray(demo.windowsConfig.startupItems) && Array.isArray(demo.windowsConfig.services) && Array.isArray(demo.windowsConfig.topProcesses));
    assert.ok(/fetch\('\/diagnostics'\)/.test(html), 'pagina nao chama /diagnostics');
});

check('reparo oficial: POST /repair usa lista fechada sem shell e pagina envia FF_HEADERS', () => {
    const srv = fs.readFileSync(path.join(__dirname, '..', 'server.js'), 'utf8');
    assert.ok(/const REPAIR_ACTIONS = Object\.freeze\(/.test(srv), 'REPAIR_ACTIONS ausente');
    assert.ok(/app\.post\('\/repair'/.test(srv), 'rota POST /repair ausente');
    assert.ok(/Object\.prototype\.hasOwnProperty\.call\(REPAIR_ACTIONS, action\)/.test(srv), 'validacao hasOwnProperty ausente');
    assert.ok(/dism_check[\s\S]*sfc_scan[\s\S]*flush_dns[\s\S]*mdsched/.test(srv), '4 acoes oficiais ausentes');
    assert.ok(!/require\('child_process'\)[^\n]*\bexec\b/.test(srv) && !/shell\s*:\s*true/.test(srv), 'server.js nao deve usar child_process.exec nem shell: true');
    assert.ok(/fetch\('\/repair',\s*\{\s*method: 'POST',\s*headers: FF_HEADERS/.test(html), 'pagina nao envia FF_HEADERS em /repair');
    // Request guard continua recusando POST /repair sem X-FrameForge
    assert.strictEqual(checkRequest({ method: 'POST', host: 'localhost:3000', origin: local }, PORT).ok, false);
});

check('debloat UWP e win11bloat: lista fechada de 14 apps, validacao estrita e FF_HEADERS em /debloat', () => {
    const srv = fs.readFileSync(path.join(__dirname, '..', 'server.js'), 'utf8');
    assert.ok(/const BLOATWARE_CATALOG = Object\.freeze\(/.test(srv), 'BLOATWARE_CATALOG ausente');
    assert.ok(/app\.get\('\/bloatware'/.test(srv), 'rota GET /bloatware ausente');
    assert.ok(/app\.post\('\/debloat'/.test(srv), 'rota POST /debloat ausente');
    assert.ok(/Object\.prototype\.hasOwnProperty\.call\(BLOATWARE_BY_ID, pkg\)/.test(srv), 'validacao hasOwnProperty em /debloat ausente');
    assert.ok(!/Microsoft\.WindowsStore/.test(srv), 'Microsoft Store nunca pode entrar no BLOATWARE_CATALOG');
    assert.ok(/'win11bloat'/.test(srv), 'modulo win11bloat ausente em VALID_OPTIONS');
    assert.ok(/fetch\('\/bloatware'\)/.test(html), 'pagina nao chama /bloatware');
    assert.ok(/fetch\('\/debloat',\s*\{\s*method: 'POST',\s*headers: FF_HEADERS/.test(html), 'pagina nao envia FF_HEADERS em /debloat');
});

check('F01: fechar a janela do app shell pede POST /quit e so mata o node depois do tempo limite', () => {
    const cs = fs.readFileSync(process.env.FF_MAINWINDOW || path.join(__dirname, '..', 'app-shell', 'MainWindow.xaml.cs'), 'utf8');
    const closing = (cs.match(/private async void OnClosing\([\s\S]*?\n    \}\n/) || [''])[0];
    assert.ok(/Closing \+= OnClosing;/.test(cs), 'janela nao trata Closing');
    assert.ok(/e\.Cancel = true;/.test(closing), 'Closing nao segura o fechamento enquanto pede /quit');
    assert.ok(/HttpMethod\.Post, _appUrl \+ "quit"/.test(closing), 'Closing nao chama POST /quit');
    assert.ok(/"Origin", _appUrl\.TrimEnd\('\/'\)/.test(closing) && /"X-FrameForge", "1"/.test(closing), 'POST /quit sem Origin ou X-FrameForge');
    assert.ok(/"waiting"/.test(closing) && /MessageBoxButton\.YesNo/.test(closing), 'nao pergunta se espera a operacao em andamento');
    assert.ok(/WaitForExitAsync\(cts\.Token\)/.test(closing) && /QuitWaitLimit/.test(closing), 'nao espera o node sair com tempo limite');
    assert.ok(!/Kill\(/.test(closing), 'Closing nao pode matar o node direto');
    // O guard aceita exatamente o que o app shell manda (Host 127.0.0.1:porta e Origin sem a barra final)
    assert.ok(checkRequest({ method: 'POST', host: '127.0.0.1:47300', origin: 'http://127.0.0.1:47300', marker: '1' }, 47300).ok);
    const srv = fs.readFileSync(path.join(__dirname, '..', 'server.js'), 'utf8');
    assert.ok(/res\.json\(\{ ok: true, waiting: busy \}\);\s*if \(busy\) quitWhenIdle = true;/.test(srv), '/quit deixou de esperar a execucao em andamento');
});

if (fails) { console.log(fails + ' FALHA(S)'); process.exit(1); }
console.log('TODOS OS TESTES PASSARAM');
