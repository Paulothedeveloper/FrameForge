// Teste de fumaca do app shell com o WebView2. Rodar a cada release do runtime
// (agora a cada 2 semanas), depois de ler as notas de versao:
// https://learn.microsoft.com/microsoft-edge/webview2/release-notes
// 1) As flags de navegador passadas ao WebView2 ficam numa lista fechada; flag
//    removida pelo runtime (ex.: msAbydosHandwritingAttr a partir da v159) nao entra.
// 2) Sobe o server.js numa porta livre e confirma que a pagina que o WebView2
//    abre carrega (200 + HTML do FrameForge), o mesmo teste que o MainWindow faz.
// Uso: node tests/webview2.test.js  (sai com codigo 1 se algo falhar)
const assert = require('assert');
const fs = require('fs');
const http = require('http');
const net = require('net');
const path = require('path');
const { spawn } = require('child_process');

const ROOT = path.join(__dirname, '..');
// Flags aceitas hoje, todas contra a tela preta (oclusao do Windows 11 e GPU hibrida).
// Flag nova so entra aqui depois de conferir nas notas do runtime que ela existe.
const ALLOWED_FLAGS = ['--disable-features=CalculateNativeWinOcclusion', '--disable-gpu-vsync'];
// Flags que o runtime anunciou que vai remover ou ja removeu.
const REMOVED_FLAGS = [/msAbydosHandwritingAttr/i];

let fails = 0;
async function check(name, fn) {
    try { await fn(); console.log('PASS  ' + name); }
    catch (e) { fails++; console.log('FAIL  ' + name + ' -> ' + e.message); }
}

function browserArgs(src) {
    const found = [];
    const re = /new CoreWebView2EnvironmentOptions\(\s*"([^"]*)"/g;
    let m;
    while ((m = re.exec(src))) found.push(...m[1].split(/\s+/).filter(Boolean));
    const extra = /AdditionalBrowserArguments\s*=\s*"([^"]*)"/g;
    while ((m = extra.exec(src))) found.push(...m[1].split(/\s+/).filter(Boolean));
    return found;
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
        http.get(url, res => {
            let body = '';
            res.setEncoding('utf8');
            res.on('data', c => { body += c; });
            res.on('end', () => resolve({ status: res.statusCode, body }));
        }).on('error', reject);
    });
}

(async () => {
    const shell = ['App.xaml.cs', 'MainWindow.xaml.cs', 'OverlayWindow.xaml.cs']
        .map(f => fs.readFileSync(path.join(ROOT, 'app-shell', f), 'utf8'));

    await check('Nenhuma flag removida pelo runtime do WebView2 no app shell', () => {
        shell.forEach(src => REMOVED_FLAGS.forEach(re => assert.ok(!re.test(src), 'flag removida: ' + re)));
    });
    await check('Flags de navegador do WebView2 ficam na lista conferida', () => {
        const args = shell.flatMap(browserArgs);
        assert.ok(args.length > 0, 'nao achou CoreWebView2EnvironmentOptions no app shell');
        args.forEach(a => assert.ok(ALLOWED_FLAGS.includes(a), 'flag nao conferida nas notas do runtime: ' + a));
    });

    await check('Pagina que o WebView2 abre carrega (fumaca do server.js)', async () => {
        const port = await freePort();
        const srv = spawn(process.execPath, [path.join(ROOT, 'server.js'), '--port', String(port)], { cwd: ROOT, stdio: 'ignore' });
        try {
            let res = null;
            for (let i = 0; i < 50 && !res; i++) {
                try { res = await get(`http://127.0.0.1:${port}/`); }
                catch { await new Promise(r => setTimeout(r, 200)); }
            }
            assert.ok(res, 'servidor nao respondeu em 10s');
            assert.strictEqual(res.status, 200);
            assert.ok(/<title>FrameForge/.test(res.body), 'HTML sem o titulo do FrameForge');
        } finally {
            srv.kill();
        }
    });

    if (fails) { console.log(fails + ' FALHA(S)'); process.exit(1); }
})();
