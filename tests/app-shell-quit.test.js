// F01: fechar a janela do app nativo tem de pedir POST /quit ao servidor (que
// espera a otimizacao ou o desfazer em andamento) antes de matar o processo.
// 1) Contrato do app shell (C#, sem build aqui): le o fonte e confere a ordem.
// 2) Servidor real: sobe server.js numa porta livre e manda /quit como o app
//    shell manda (Origin + X-FrameForge), conferindo que ele sai sozinho.
// Uso: node tests/app-shell-quit.test.js  (sai com codigo 1 se algo falhar)
const assert = require('assert');
const fs = require('fs');
const net = require('net');
const http = require('http');
const path = require('path');
const { spawn } = require('child_process');

let fails = 0;
async function check(name, fn) {
    try { await fn(); console.log('PASS  ' + name); }
    catch (e) { fails++; console.log('FAIL  ' + name + ' -> ' + e.message); }
}

const src = fs.readFileSync(path.join(__dirname, '..', 'app-shell', 'MainWindow.xaml.cs'), 'utf8').replace(/\r\n/g, '\n');
function body(name) {
    const i = src.indexOf(name + '(');
    assert.ok(i >= 0, name + ' nao existe');
    return src.slice(i, src.indexOf('\n    }\n', i));
}

function freePort() {
    return new Promise((resolve) => {
        const s = net.createServer();
        s.listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => resolve(p)); });
    });
}
function post(port, route, headers) {
    return new Promise((resolve, reject) => {
        const req = http.request({ host: '127.0.0.1', port, path: route, method: 'POST', headers }, (res) => {
            let data = '';
            res.on('data', (c) => { data += c; });
            res.on('end', () => resolve({ status: res.statusCode, body: data }));
        });
        req.on('error', reject);
        req.end();
    });
}
function waitExit(child, ms) {
    return new Promise((resolve) => {
        if (child.exitCode !== null) return resolve(true);
        const t = setTimeout(() => resolve(false), ms);
        child.once('exit', () => { clearTimeout(t); resolve(true); });
    });
}
async function startServer(port) {
    const child = spawn(process.execPath, [path.join(__dirname, '..', 'server.js'), '--port', String(port)], { stdio: 'pipe' });
    await new Promise((resolve, reject) => {
        const t = setTimeout(() => reject(new Error('servidor nao subiu')), 8000);
        child.stdout.on('data', (d) => { if (String(d).includes('rodando')) { clearTimeout(t); resolve(); } });
        child.once('exit', () => { clearTimeout(t); reject(new Error('servidor saiu ao subir')); });
    });
    return child;
}

(async () => {
    await check('Fechar a janela e interceptado (Closing) antes do OnClosed', () => {
        assert.ok(/Closing \+= OnClosing;/.test(src), 'Closing nao esta ligado a OnClosing');
        const b = body('private async void OnClosing');
        assert.ok(/e\.Cancel = true;/.test(b), 'OnClosing nao segura o fechamento');
    });
    await check('OnClosing pede /quit ao servidor antes de encerrar', () => {
        const b = body('private async void OnClosing');
        assert.ok(b.includes('RequestServerQuit'), 'OnClosing nao chama RequestServerQuit');
        assert.ok(b.indexOf('RequestServerQuit') < b.indexOf('WaitServerExit'), 'espera antes de pedir /quit');
        const q = body('private async Task<bool> RequestServerQuit');
        assert.ok(q.includes('"quit"') || q.includes('quit"'), 'RequestServerQuit nao chama /quit');
        assert.ok(q.includes('"Origin"') && q.includes('"X-FrameForge"'), 'faltam Origin e X-FrameForge (o servidor recusaria com 403)');
    });
    await check('Com execucao em andamento pergunta ao usuario se quer esperar', () => {
        const b = body('private async void OnClosing');
        assert.ok(/if \(waiting\)/.test(b) && b.includes('MessageBox.Show'), 'nao pergunta quando waiting');
    });
    await check('Matar a arvore so depois do tempo limite (OnClosed -> StopServer)', () => {
        const w = body('private async Task WaitServerExit');
        assert.ok(w.includes('WaitForExitAsync'), 'nao espera o servidor sair');
        assert.ok(!w.includes('Kill('), 'WaitServerExit nao deve matar; quem mata e o StopServer no OnClosed');
    });

    const port = await freePort();
    let child;
    await check('Servidor real: /quit sem X-FrameForge e recusado e o servidor continua', async () => {
        child = await startServer(port);
        const r = await post(port, '/quit', { Origin: `http://127.0.0.1:${port}` });
        assert.strictEqual(r.status, 403);
        assert.strictEqual(await waitExit(child, 500), false, 'servidor saiu sem autorizacao');
    });
    await check('Servidor real: /quit como o app shell manda faz o servidor ocioso sair sozinho', async () => {
        const r = await post(port, '/quit', { Origin: `http://127.0.0.1:${port}`, 'X-FrameForge': '1' });
        assert.strictEqual(r.status, 200);
        assert.strictEqual(JSON.parse(r.body).waiting, false);
        assert.strictEqual(await waitExit(child, 3000), true, 'servidor nao saiu');
        assert.strictEqual(child.exitCode, 0);
    });
    if (child && child.exitCode === null) child.kill();

    if (fails) { console.log(`\n${fails} falha(s)`); process.exit(1); }
    console.log('\nTudo certo');
})();
