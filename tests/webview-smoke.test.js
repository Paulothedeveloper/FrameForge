// Teste de fumaca do app shell (WebView2). Rode a cada release do runtime WebView2
// (ciclo de 2 semanas), depois de ler as notas de versao:
// https://learn.microsoft.com/microsoft-edge/webview2/release-notes
// 1) Confere que os argumentos de navegador passados ao WebView2 em MainWindow.xaml.cs
//    estao todos na lista revisada abaixo (nada obsoleto, ex.: msAbydosHandwritingAttr,
//    removido a partir da v159). Flag nova ou removida pelo runtime: revise e atualize a lista.
// 2) Sobe o server.js numa porta livre e confirma que a pagina que o WebView2 abre carrega.
// Uso: npm install && node tests/webview-smoke.test.js  (sai com codigo 1 se algo falhar)
const assert = require('assert');
const fs = require('fs');
const http = require('http');
const net = require('net');
const path = require('path');
const { spawn } = require('child_process');

const ROOT = path.join(__dirname, '..');
// Revisadas: correcao da tela preta (oclusao nativa do Windows 11 / GPU hibrida).
const REVIEWED_SWITCHES = ['--disable-features', '--disable-gpu-vsync'];
const REVIEWED_FEATURES = ['CalculateNativeWinOcclusion'];
const OBSOLETE = [/msAbydosHandwritingAttr/i];

let fails = 0;
async function check(name, fn) {
    try { await fn(); console.log('PASS  ' + name); }
    catch (e) { fails++; console.log('FAIL  ' + name + ' -> ' + e.message); }
}

function browserArgs() {
    const src = fs.readFileSync(path.join(ROOT, 'app-shell', 'MainWindow.xaml.cs'), 'utf8');
    const calls = [...src.matchAll(/new CoreWebView2EnvironmentOptions\(\s*"([^"]*)"/g)].map(m => m[1]);
    assert.strictEqual(calls.length, 1, 'esperado 1 CoreWebView2EnvironmentOptions com argumentos, achou ' + calls.length);
    return calls[0];
}

function freePort() {
    return new Promise((resolve, reject) => {
        const s = net.createServer();
        s.once('error', reject);
        s.listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => resolve(p)); });
    });
}

function get(url) {
    return new Promise((resolve, reject) => {
        const req = http.get(url, res => {
            let body = '';
            res.setEncoding('utf8');
            res.on('data', c => { body += c; });
            res.on('end', () => resolve({ status: res.statusCode, body }));
        });
        req.on('error', reject);
        req.setTimeout(1000, () => req.destroy(new Error('timeout')));
    });
}

(async () => {
    await check('nenhum argumento obsoleto passado ao WebView2 (ex.: msAbydosHandwritingAttr)', () => {
        const shell = ['MainWindow.xaml.cs', 'App.xaml.cs', 'OverlayWindow.xaml.cs']
            .map(f => fs.readFileSync(path.join(ROOT, 'app-shell', f), 'utf8')).join('\n');
        for (const re of OBSOLETE) assert.ok(!re.test(shell), 'argumento obsoleto encontrado: ' + re);
        assert.ok(!/AdditionalBrowserArguments|WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS/.test(shell),
            'argumentos fora do CoreWebView2EnvironmentOptions: inclua neste teste');
    });

    await check('argumentos do WebView2 estao todos na lista revisada', () => {
        for (const arg of browserArgs().split(/\s+/).filter(Boolean)) {
            const [sw, val] = arg.split('=');
            assert.ok(REVIEWED_SWITCHES.includes(sw), 'switch nao revisado: ' + sw);
            if (sw === '--disable-features' || sw === '--enable-features') {
                for (const f of (val || '').split(',')) assert.ok(REVIEWED_FEATURES.includes(f), 'feature nao revisada: ' + f);
            }
        }
    });

    await check('server.js sobe e a pagina do WebView2 carrega (GET / = 200 com o app)', async () => {
        const port = await freePort();
        const child = spawn(process.execPath, [path.join(ROOT, 'server.js'), '--port', String(port)],
            { cwd: ROOT, stdio: ['ignore', 'ignore', 'pipe'] });
        let stderr = '';
        child.stderr.on('data', d => { stderr += d; });
        try {
            let res = null;
            // Mesmo laco do MainWindow.OnLoaded: ate 60 tentativas a cada 200ms.
            for (let i = 0; i < 60 && !res; i++) {
                if (child.exitCode !== null) throw new Error('server.js saiu (' + child.exitCode + '): ' + stderr.trim().slice(0, 300));
                try { res = await get('http://127.0.0.1:' + port + '/'); }
                catch { await new Promise(r => setTimeout(r, 200)); }
            }
            assert.ok(res, 'o motor local nao respondeu');
            assert.strictEqual(res.status, 200);
            assert.ok(/<title>FrameForge<\/title>/.test(res.body), 'pagina sem <title>FrameForge</title>');
        } finally {
            child.kill();
        }
    });

    if (fails) { console.log(fails + ' FALHA(S)'); process.exit(1); }
    console.log('OK');
})();
