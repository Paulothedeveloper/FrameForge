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

// --- pagina ---
const html = fs.readFileSync(path.join(__dirname, '..', 'index.html'), 'utf8');

check('pagina envia X-FrameForge em todos os POST e usa URL relativa', () => {
    const posts = html.match(/fetch\([^)]*method: 'POST'[^)]*\)/gs) || [];
    assert.strictEqual(posts.length, 3, 'esperava 3 POST, achei ' + posts.length);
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

if (fails) { console.log(fails + ' FALHA(S)'); process.exit(1); }
console.log('TODOS OS TESTES PASSARAM');
