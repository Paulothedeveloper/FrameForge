const express = require('express');
const { execFile, execFileSync, spawn } = require('child_process');
const fs = require('fs');
const path = require('path');
const { checkRequest } = require('./lib/request-guard');
const { JOURNAL_NAME, viewEntry, viewRuns, parseUndoRequest } = require('./lib/journal-view');
const perf = require('./lib/perf');

const app = express();
// Porta: --port N (o lancador passa assim porque a elevacao nao herda o ambiente),
// depois a variavel PORT, depois 3000. So inteiro de 1024 a 65535.
const portArg = process.argv.indexOf('--port') > 0 ? Number(process.argv[process.argv.indexOf('--port') + 1]) : NaN;
const PORT = Number.isInteger(portArg) && portArg >= 1024 && portArg <= 65535 ? portArg : (process.env.PORT || 3000);

// Lista fechada de opcoes validas — nunca interpolar entrada do cliente
// diretamente numa string de shell. Sem isso, um POST malicioso em /optimize
// podia injetar comandos arbitrarios no PowerShell, que roda como Administrador.
const VALID_OPTIONS = new Set([
    'power', 'hibernation', 'registry', 'services', 'network', 'networkpro', 'temp',
    'diskcleanup', 'ssdopt', 'telemetry', 'win11bloat', 'win11ai', 'privacydeep', 'explorer',
    'inputlag', 'gaming', 'dev', 'startup', 'pagefile', 'defender',
    'updates', 'video', 'background', 'boot', 'priority', 'gpu', 'hags'
]);

function isElevated() {
    // "net session" so termina com codigo 0 num processo elevado.
    try { execFileSync('net', ['session'], { stdio: 'ignore', timeout: 10000 }); return true; } catch (e) { return false; }
}
const ELEVATED = isElevated();

// --- Modo de demonstracao: node server.js --demo <pasta> ---
// Para testar e gravar a pagina inteira sem tocar na maquina. Escolhido SO na
// linha de comando (nenhuma requisicao liga ou desliga) e recusado em processo
// elevado. Nele: a leitura da maquina vem de tests/fixtures, toda execucao e
// simulacao (-DryRun), o diario e a pasta <pasta>\journal desfeita pelo
// tests/demo-undo.ps1 (que so aceita a chave de teste em HKCU) e /reboot nao
// faz nada.
const demoArg = process.argv.indexOf('--demo');
const DEMO_DIR = demoArg > 0 ? path.resolve(process.argv[demoArg + 1] || '') : null;
if (DEMO_DIR) {
    if (ELEVATED) { console.error('Modo de demonstracao recusado: processo elevado.'); process.exit(1); }
    if (!fs.existsSync(DEMO_DIR)) { console.error('Pasta de demonstracao nao existe: ' + DEMO_DIR); process.exit(1); }
}
const FIXTURE_DIR = path.join(__dirname, 'tests', 'fixtures');
let demoFixture = 'notebook-instavel';

const JOURNAL_DIR = DEMO_DIR
    ? path.join(DEMO_DIR, 'journal')
    : path.join(process.env.ProgramData || 'C:\\ProgramData', 'FrameForge', 'journal');

// Uma execucao por vez: otimizar e desfazer escrevem no mesmo diario.
let busy = false;
let quitWhenIdle = false;
function release() {
    busy = false;
    if (quitWhenIdle) process.exit(0);
}

// So a propria pagina, aberta nesta maquina, fala com este servidor: Host e
// Origin exatos, e todo POST precisa do cabecalho X-FrameForge. As regras e o
// porque estao em lib/request-guard.js.
function localOnly(req, res, next) {
    const verdict = checkRequest({
        method: req.method,
        host: req.get('host'),
        origin: req.get('origin'),
        marker: req.get('x-frameforge')
    }, PORT);
    if (verdict.ok) return next();
    return res.status(verdict.status).json({ error: verdict.reason });
}

// Pasta e arquivo de log de uma execucao. Lanca se nao der para criar.
function newLogFile(prefix) {
    const logDir = path.join(__dirname, '.logs');
    fs.mkdirSync(logDir, { recursive: true });
    return path.join(logDir, `${prefix}-${Date.now()}.log`);
}

// execFile com lista de argumentos (nada passa por cmd.exe). No estouro do
// tempo a ARVORE inteira e encerrada com taskkill /T: matar so o powershell
// deixaria DISM e jobs rodando com "busy" ja liberado. O retorno e chamado em
// QUALQUER saida (fim normal, erro ao iniciar, tempo esgotado), e so depois
// que o processo morreu.
const POWERSHELL = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File'];
function runPowerShell(args, timeoutMs, done) {
    let timedOut = false;
    const child = execFile('powershell.exe', [...POWERSHELL, ...args],
        { cwd: __dirname, maxBuffer: 10 * 1024 * 1024 },
        (err, stdout) => { clearTimeout(timer); done(err, timedOut, stdout); });
    const timer = setTimeout(() => {
        timedOut = true;
        execFile('taskkill', ['/T', '/F', '/PID', String(child.pid)], () => {});
    }, timeoutMs);
    return child;
}
const OPTIMIZE_TIMEOUT_MS = 60 * 60 * 1000; // DISM pode levar dezenas de minutos
const UNDO_TIMEOUT_MS = 5 * 60 * 1000;

app.use(express.json());
app.use(localOnly);
// So o que a pagina usa e servido: o resto da pasta (scripts, testes, logs) nao.
const PUBLIC_FILES = new Set(['/', '/index.html', '/favicon.ico']);
app.use((req, res, next) => {
    if (req.method !== 'GET' && req.method !== 'HEAD') return next();
    if (PUBLIC_FILES.has(req.path)) return res.sendFile(path.join(__dirname, req.path === '/' ? 'index.html' : req.path.slice(1)));
    const asset = /^\/(fonts|assets)\/[A-Za-z0-9._-]+$/.exec(req.path);
    if (asset) return res.sendFile(path.join(__dirname, req.path.slice(1)), (err) => { if (err) res.status(404).end(); });
    next();
});

// Deteccao de hardware/apps instalados + perfil da maquina (notebook, log de
// eventos, utilitario do fabricante) e a lista do que sera pulado: so leitura,
// nao precisa de admin, roda assim que a pagina abre (antes mesmo da elevacao
// do servidor). O perfil nunca volta do cliente: o optimizer.ps1 le de novo.
// "server" diz a pagina se da para aplicar (elevado) e se e demonstracao.
app.get('/hardware', (req, res) => {
    const args = [path.join(__dirname, 'hardware-detect.ps1')];
    if (DEMO_DIR) {
        // Perfil escolhido por nome, so entre os arquivos que existem em tests/fixtures.
        const wanted = String(req.query.perfil || demoFixture);
        if (wanted === 'falha') return res.status(500).json({ error: 'Falha ao detectar hardware' });
        const known = fs.readdirSync(FIXTURE_DIR).filter(f => f.endsWith('.json') && f !== 'perf-demo.json' && f !== 'diagnostics-demo.json').map(f => f.slice(0, -5));
        if (known.includes(wanted)) demoFixture = wanted;
        args.push('-FromFile', path.join(FIXTURE_DIR, demoFixture + '.json'));
    }
    runPowerShell(args, 30000, (err, timedOut, stdout) => {
        if (err) {
            return res.status(500).json({ error: 'Falha ao detectar hardware' });
        }
        try {
            const data = JSON.parse(String(stdout).trim());
            data.server = { elevated: ELEVATED, demo: !!DEMO_DIR };
            res.json(data);
        } catch (e) {
            res.status(500).json({ error: 'Resposta de deteccao invalida' });
        }
    });
});

// Leitura ao vivo (CPU, memoria, GPU, processos) para a tela Desempenho. So leitura.
app.get('/perf', async (req, res) => {
    if (DEMO_DIR) {
        const base = JSON.parse(fs.readFileSync(path.join(FIXTURE_DIR, 'perf-demo.json'), 'utf8'));
        return res.json(perf.demoPerf(base, Date.now()));
    }
    try { res.json(await perf.readPerf()); } catch (e) { res.status(500).json({ error: 'Falha ao ler o desempenho' }); }
});

// Diagnostico profundo somente leitura do Windows e de todos os discos (C:, D:, ...).
app.get('/diagnostics', (req, res) => {
    if (DEMO_DIR) {
        try {
            const demo = JSON.parse(fs.readFileSync(path.join(FIXTURE_DIR, 'diagnostics-demo.json'), 'utf8'));
            demo.server = { elevated: ELEVATED, demo: true };
            return res.json(demo);
        } catch (e) {
            return res.status(500).json({ error: 'Falha ao carregar diagnostico de demonstracao' });
        }
    }
    const args = [path.join(__dirname, 'lib', 'diagnostics.ps1')];
    runPowerShell(args, 45000, (err, timedOut, stdout) => {
        if (err || timedOut) {
            return res.status(500).json({ error: timedOut ? 'Tempo esgotado na leitura de diagnostico' : 'Falha ao executar diagnostico' });
        }
        try {
            const data = JSON.parse(String(stdout).trim());
            data.server = { elevated: ELEVATED, demo: false };
            res.json(data);
        } catch (e) {
            res.status(500).json({ error: 'Resposta de diagnostico invalida' });
        }
    });
});

// Diarios da pasta, em palavras, para a tela Historico. So leitura. Arquivo
// ilegivel aparece como ilegivel; nada do conteudo vira comando.
function listJournalNames() {
    try {
        return fs.readdirSync(JOURNAL_DIR).filter(n => JOURNAL_NAME.test(n));
    } catch (e) {
        return [];
    }
}
app.get('/journal', (req, res) => {
    const files = listJournalNames().sort().slice(-200).map(name => {
        let doc = null;
        try {
            const full = path.join(JOURNAL_DIR, name);
            if (fs.statSync(full).size <= 5 * 1024 * 1024) doc = JSON.parse(fs.readFileSync(full, 'utf8').replace(/^\uFEFF/, ''));
        } catch (e) { doc = null; }
        return { name, doc };
    });
    let legacy = 0;
    try {
        legacy = fs.readdirSync(path.join(process.env.LOCALAPPDATA || '', 'FrameForge', 'journal')).filter(n => n.endsWith('.json')).length;
    } catch (e) { legacy = 0; }
    res.json({
        folder: DEMO_DIR ? 'pasta de demonstração' : '%ProgramData%\\FrameForge\\journal',
        runs: viewRuns(files),
        legacy: DEMO_DIR ? 0 : legacy
    });
});

// Optimization endpoint with Server-Sent Events
app.post('/optimize', (req, res) => {
    const requested = Array.isArray(req.body.options) ? req.body.options : [];
    const options = requested.filter(o => VALID_OPTIONS.has(o));
    // Simulacao: so o booleano importa; vira o argumento fixo -DryRun.
    const dryRun = DEMO_DIR ? true : req.body.dryRun === true;

    if (options.length === 0) {
        return res.status(400).json({ error: 'Nenhuma otimização válida selecionada' });
    }
    if (busy) {
        return res.status(409).json({ error: 'Já existe uma execução em andamento' });
    }
    if (!dryRun && !ELEVATED) {
        return res.status(403).json({ error: 'Para aplicar, abra o FrameForge como Administrador. Sem isso só a simulação funciona.' });
    }
    // O log NAO pode ficar em os.tmpdir() (%TEMP%): a propria opcao "temp" do
    // optimizer roda "Remove-Item $env:TEMP\*" e apagava o arquivo de log que
    // o processo estava escrevendo nesse exato momento (bug real encontrado em
    // teste end-to-end: o SSE parava de receber progresso no meio da execucao).
    let logFile;
    try {
        logFile = newLogFile('progress');
    } catch (e) {
        return res.status(500).json({ error: 'Não foi possível criar a pasta de log' });
    }
    busy = true;

    res.setHeader('Content-Type', 'text/event-stream');
    res.setHeader('Cache-Control', 'no-cache');
    res.setHeader('Connection', 'keep-alive');

    const sendEvent = (data) => {
        res.write(`data: ${JSON.stringify(data)}\n\n`);
    };

    // Write-Host capturado via pipe tem encoding imprevisivel neste PowerShell 5.1
    // (confirmado em teste real: corrompe acentos mesmo com BOM e $OutputEncoding
    // configurados). O optimizer.ps1 agora escreve o progresso em um arquivo UTF-8
    // proprio, e aqui fazemos polling desse arquivo em vez de ler o stdout do processo.

    sendEvent({ progress: 0, dryRun, status: dryRun ? 'Lendo a máquina para simular...' : 'Criando ponto de restauração...' });

    const args = [path.join(__dirname, 'optimizer.ps1'), '-Options', options.join(','), '-LogFile', logFile];
    if (dryRun) args.push('-DryRun');
    if (DEMO_DIR) args.push('-MachineFile', path.join(FIXTURE_DIR, demoFixture + '.json'));
    const child = runPowerShell(args, OPTIMIZE_TIMEOUT_MS, (err, timedOut) => finish(err, timedOut));

    let lastReadPos = 0;
    let finished = false;
    let itemCount = 0;
    // O que o optimizer realmente relatou (itens pulados, avisos, resumo do
    // diario). Linhas "[n/total] ..." sao so progresso e ficam de fora.
    const summary = [];

    const pollLog = () => {
        if (finished) return;
        fs.stat(logFile, (err, stats) => {
            if (err || !stats || stats.size <= lastReadPos) return;
            const stream = fs.createReadStream(logFile, { start: lastReadPos, end: stats.size - 1, encoding: 'utf8' });
            let chunk = '';
            stream.on('data', d => chunk += d);
            stream.on('end', () => {
                lastReadPos = stats.size;
                chunk.split('\n').filter(l => l.trim()).forEach(line => {
                    line = line.trim();
                    if (line.startsWith('[PROGRESS:')) {
                        const match = line.match(/\[PROGRESS:(\d+)\]/);
                        if (match) sendEvent({ progress: parseInt(match[1]) });
                    } else if (line.startsWith('[MODULE:')) {
                        const match = line.match(/^\[MODULE:([a-z0-9]+):(start|done|skipped)\]$/);
                        if (match && VALID_OPTIONS.has(match[1])) sendEvent({ module: match[1], state: match[2] });
                    } else if (line.startsWith('[ITEM:')) {
                        try { sendEvent({ item: viewEntry(JSON.parse(line.slice(6, -1)), itemCount++) }); } catch (e) { /* linha cortada: ignora */ }
                    } else if (line.startsWith('[STATUS:')) {
                        const status = line.replace('[STATUS:', '').replace(/\]$/, '');
                        if (!status.startsWith('[') && !summary.includes(status)) summary.push(status);
                        sendEvent({ status });
                    } else if (line.startsWith('[ERROR:')) {
                        const status = 'Erro: ' + line.replace('[ERROR:', '').replace(/\]$/, '');
                        summary.push(status);
                        sendEvent({ status });
                    }
                });
            });
        });
    };

    const pollInterval = setInterval(pollLog, 300);

    if (child.stderr) {
        child.stderr.on('data', (data) => {
            console.error('Error:', data.toString());
        });
    }

    function finish(err, timedOut) {
        let endStatus = dryRun ? 'Simulação concluída. Nada foi alterado.' : 'Otimização completa!';
        if (timedOut) endStatus = 'Tempo esgotado: a otimização foi interrompida. O que já foi aplicado está no diário e pode ser desfeito.';
        else if (err) endStatus = `Processo terminou com código ${err.code}`;
        pollLog(); // uma ultima leitura para pegar qualquer linha final
        clearInterval(pollInterval);

        setTimeout(() => {
            finished = true;
            fs.unlink(logFile, () => {});
            sendEvent({
                progress: 100,
                complete: true,
                dryRun,
                failed: !!(err || timedOut),
                status: endStatus,
                results: summary
            });
            res.end();
            release();
        }, 600); // da tempo da ultima leitura do arquivo terminar
    }
});

// Desfazer: roda o optimizer.ps1 em modo -Undo. Sem corpo, reverte todas as
// execucoes ainda nao desfeitas, da mais nova a mais antiga. Com { journal }
// reverte uma execucao; com { journal, index }, um item dela. O nome do diario
// so vale se for um dos arquivos que o servidor acabou de listar na pasta, e
// o indice e um inteiro: nenhum texto do cliente entra no comando.
app.post('/undo', (req, res) => {
    const parsed = parseUndoRequest(req.body, listJournalNames());
    if (!parsed.ok) {
        return res.status(400).json({ error: 'Pedido de desfazer inválido' });
    }
    if (!DEMO_DIR && !ELEVATED) {
        return res.status(403).json({ error: 'Para desfazer, abra o FrameForge como Administrador.' });
    }
    if (busy) {
        return res.status(409).json({ error: 'Já existe uma execução em andamento' });
    }
    let logFile;
    try {
        logFile = newLogFile('undo');
    } catch (e) {
        return res.status(500).json({ error: 'Não foi possível criar a pasta de log' });
    }
    busy = true;

    const args = DEMO_DIR
        ? [path.join(__dirname, 'tests', 'demo-undo.ps1'), '-JournalDir', JOURNAL_DIR, '-LogFile', logFile]
        : [path.join(__dirname, 'optimizer.ps1'), '-Undo', '-LogFile', logFile];
    if (parsed.journal) args.push('-Journal', path.join(JOURNAL_DIR, parsed.journal));
    args.push(...parsed.args);

    runPowerShell(args, UNDO_TIMEOUT_MS, (err) => {
        fs.readFile(logFile, 'utf8', (readErr, text) => {
            fs.unlink(logFile, () => {});
            const lines = (text || '').split('\n')
                .map(l => l.trim().match(/^\[(STATUS|ERROR):(.*)\]$/))
                .filter(Boolean)
                .map(m => (m[1] === 'ERROR' ? 'Erro: ' : '') + m[2]);
            if (err && lines.length === 0) {
                res.status(500).json({ error: 'Não foi possível desfazer: o script não chegou a rodar.' });
            } else {
                if (err) lines.push('Erro: o desfazer não terminou; rode de novo para concluir.');
                res.json({ ok: !err, lines });
            }
            release();
        });
    });
});

// Lista fechada de ferramentas oficiais de reparo do Windows: nenhum argumento
// vem do cliente e nada passa por shell (execFile/spawn com lista fixa).
const REPAIR_ACTIONS = Object.freeze({
    dism_check: Object.freeze({ exe: 'dism.exe', args: ['/Online', '/Cleanup-Image', '/CheckHealth'], requiresAdmin: true, timeoutMs: 3 * 60 * 1000, detached: false }),
    sfc_scan: Object.freeze({ exe: 'sfc.exe', args: ['/scannow'], requiresAdmin: true, timeoutMs: 10 * 60 * 1000, detached: false }),
    flush_dns: Object.freeze({ exe: 'ipconfig.exe', args: ['/flushdns'], requiresAdmin: false, timeoutMs: 30 * 1000, detached: false }),
    mdsched: Object.freeze({ exe: 'mdsched.exe', args: [], requiresAdmin: false, timeoutMs: 10 * 1000, detached: true })
});

app.post('/repair', (req, res) => {
    const action = req.body && typeof req.body.action === 'string' ? req.body.action : '';
    if (!Object.prototype.hasOwnProperty.call(REPAIR_ACTIONS, action)) {
        return res.status(400).json({ ok: false, error: 'Ação de reparo desconhecida.' });
    }
    const spec = REPAIR_ACTIONS[action];
    if (DEMO_DIR) {
        return res.json({ ok: true, demo: true, action, exitCode: 0, output: 'Modo demonstração: comando oficial não executado.' });
    }
    if (spec.requiresAdmin && !ELEVATED) {
        return res.status(403).json({ ok: false, error: 'Esta verificação exige abrir o FrameForge como Administrador.' });
    }
    if (spec.detached) {
        try {
            const child = spawn(spec.exe, spec.args, { detached: true, stdio: 'ignore', windowsHide: false });
            child.unref();
            return res.json({ ok: true, action, exitCode: 0, output: 'Diagnóstico de Memória do Windows aberto. Escolha se deseja reiniciar agora ou na próxima inicialização.' });
        } catch (e) {
            return res.status(500).json({ ok: false, error: 'Não foi possível abrir o Diagnóstico de Memória do Windows.' });
        }
    }
    if (busy) {
        return res.status(409).json({ ok: false, error: 'Já existe uma execução em andamento.' });
    }
    busy = true;
    let timedOut = false;
    const child = execFile(spec.exe, spec.args, { windowsHide: true, maxBuffer: 4 * 1024 * 1024 }, (err, stdout, stderr) => {
        clearTimeout(timer);
        const clean = (s) => String(s || '').replace(/\u0000/g, '').trim();
        const combined = [clean(stdout), clean(stderr)].filter(Boolean).join('\n');
        const exitCode = err && typeof err.code === 'number' ? err.code : (err ? 1 : 0);
        if (timedOut) {
            res.json({ ok: false, action, exitCode: -1, output: 'Tempo esgotado ao executar a ferramenta oficial.' });
        } else {
            res.json({ ok: !err, action, exitCode, output: combined || (err ? 'Comando terminou com erro.' : 'Concluído.') });
        }
        release();
    });
    const timer = setTimeout(() => {
        timedOut = true;
        execFile('taskkill', ['/T', '/F', '/PID', String(child.pid)], () => {});
    }, spec.timeoutMs);
});

// Lista fechada segura de 24 apps UWP de consumo (nunca Store, Calculadora, Fotos,
// Notepad, Terminal, WebView2 ou componentes do sistema).
const BLOATWARE_CATALOG = Object.freeze([
    Object.freeze({ id: 'Clipchamp.Clipchamp', name: 'Microsoft Clipchamp', category: 'Mídia' }),
    Object.freeze({ id: 'Microsoft.ZuneMusic', name: 'Reprodutor de Mídia (Zune Music)', category: 'Mídia' }),
    Object.freeze({ id: 'Microsoft.ZuneVideo', name: 'Filmes e TV (Zune Video)', category: 'Mídia' }),
    Object.freeze({ id: 'Microsoft.BingNews', name: 'Microsoft News', category: 'Notícias' }),
    Object.freeze({ id: 'Microsoft.BingWeather', name: 'Clima (Bing Weather)', category: 'Notícias' }),
    Object.freeze({ id: 'Microsoft.BingFinance', name: 'Finanças (Bing Finance)', category: 'Notícias' }),
    Object.freeze({ id: 'Microsoft.BingSports', name: 'Esportes (Bing Sports)', category: 'Notícias' }),
    Object.freeze({ id: 'Microsoft.BingSearch', name: 'Bing Search App', category: 'Notícias' }),
    Object.freeze({ id: 'Microsoft.MicrosoftSolitaireCollection', name: 'Solitaire & Casual Games', category: 'Jogos' }),
    Object.freeze({ id: 'Microsoft.GamingApp', name: 'App Xbox (GamingApp)', category: 'Jogos' }),
    Object.freeze({ id: 'Microsoft.XboxGamingOverlay', name: 'Xbox Game Bar Overlay', category: 'Jogos' }),
    Object.freeze({ id: 'Microsoft.549981C3F5F10', name: 'Cortana', category: 'Assistente' }),
    Object.freeze({ id: 'Microsoft.WindowsFeedbackHub', name: 'Hub de Feedback', category: 'Telemetria' }),
    Object.freeze({ id: 'Microsoft.GetHelp', name: 'Obter Ajuda', category: 'Suporte' }),
    Object.freeze({ id: 'Microsoft.Getstarted', name: 'Dicas (Get Started)', category: 'Sugestões' }),
    Object.freeze({ id: 'Microsoft.People', name: 'Pessoas (People)', category: 'Comunicação' }),
    Object.freeze({ id: 'MicrosoftTeams', name: 'Microsoft Teams (consumo)', category: 'Comunicação' }),
    Object.freeze({ id: 'Microsoft.SkypeApp', name: 'Skype (UWP)', category: 'Comunicação' }),
    Object.freeze({ id: 'Microsoft.YourPhone', name: 'Vincular ao Celular (Phone Link)', category: 'Sincronização' }),
    Object.freeze({ id: 'Microsoft.MicrosoftOfficeHub', name: 'Microsoft 365 (Office Hub)', category: 'Promoção' }),
    Object.freeze({ id: 'Microsoft.Todos', name: 'Microsoft To Do', category: 'Produtividade' }),
    Object.freeze({ id: 'Microsoft.PowerAutomateDesktop', name: 'Power Automate Desktop', category: 'Produtividade' }),
    Object.freeze({ id: 'Microsoft.Microsoft3DViewer', name: 'Visualizador 3D', category: '3D / VR' }),
    Object.freeze({ id: 'Microsoft.MixedReality.Portal', name: 'Portal de Realidade Mista', category: '3D / VR' })
]);
const BLOATWARE_BY_ID = Object.freeze(Object.fromEntries(BLOATWARE_CATALOG.map(a => [a.id, a])));

// Lista quais dos 14 apps da lista fechada estao instalados (somente leitura).
app.get('/bloatware', (req, res) => {
    if (DEMO_DIR) {
        const demoInstalled = new Set(['Clipchamp.Clipchamp', 'Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.MicrosoftSolitaireCollection', 'Microsoft.WindowsFeedbackHub', 'Microsoft.Getstarted']);
        return res.json({
            demo: true,
            apps: BLOATWARE_CATALOG.map(a => Object.assign({}, a, { installed: demoInstalled.has(a.id) }))
        });
    }
    const psCmd = 'Get-AppxPackage | Select-Object -ExpandProperty Name | ConvertTo-Json -Compress';
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', psCmd],
        { windowsHide: true, timeout: 25000, maxBuffer: 4 * 1024 * 1024 },
        (err, stdout) => {
            if (err) return res.status(500).json({ error: 'Falha ao ler pacotes UWP instalados.' });
            let names = [];
            try {
                const parsed = JSON.parse(String(stdout || '[]').trim() || '[]');
                names = Array.isArray(parsed) ? parsed : (parsed ? [parsed] : []);
            } catch (e) { names = []; }
            const installedSet = new Set(names.map(n => String(n)));
            res.json({
                demo: false,
                apps: BLOATWARE_CATALOG.map(a => Object.assign({}, a, { installed: installedSet.has(a.id) }))
            });
        }
    );
});

// Remove apenas pacotes explicitamente presentes em BLOATWARE_CATALOG.
app.post('/debloat', (req, res) => {
    const requested = req.body && Array.isArray(req.body.packages) ? req.body.packages : null;
    if (!requested || requested.length === 0) {
        return res.status(400).json({ ok: false, error: 'Selecione pelo menos um aplicativo da lista.' });
    }
    const unique = [];
    for (const pkg of requested) {
        if (typeof pkg !== 'string' || !Object.prototype.hasOwnProperty.call(BLOATWARE_BY_ID, pkg)) {
            return res.status(400).json({ ok: false, error: 'Pacote fora da lista fechada segura: ' + String(pkg) });
        }
        if (!unique.includes(pkg)) unique.push(pkg);
    }
    const dryRun = DEMO_DIR ? true : (req.body.dryRun === true);
    const removeProvisioned = req.body.removeProvisioned === true;
    if (dryRun) {
        return res.json({
            ok: true,
            dryRun: true,
            results: unique.map(id => ({
                id,
                name: BLOATWARE_BY_ID[id].name,
                status: 'simulated',
                message: removeProvisioned
                    ? 'Simulação: remoção + Provisioned Package simulada (nada foi alterado).'
                    : 'Simulação: nenhum app foi removido.'
            }))
        });
    }
    if (busy) {
        return res.status(409).json({ ok: false, error: 'Já existe uma execução em andamento.' });
    }
    busy = true;
    const results = [];
    const runNext = (idx) => {
        if (idx >= unique.length) {
            release();
            return res.json({ ok: true, dryRun: false, results });
        }
        const id = unique[idx];
        // id ja validado contra BLOATWARE_BY_ID (somente [A-Za-z0-9.])
        const provCmd = (removeProvisioned && ELEVATED)
            ? `; try { Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -eq '${id}' } | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null } catch {}`
            : '';
        const cmd = `$p = @(Get-AppxPackage -Name '${id}'); if ($p.Count -eq 0) { 'NOT_FOUND' } else { $p | Remove-AppxPackage -ErrorAction Stop${provCmd}; 'REMOVED' }`;
        execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', cmd],
            { windowsHide: true, timeout: 60000, maxBuffer: 2 * 1024 * 1024 },
            (err, stdout, stderr) => {
                const out = String(stdout || '').trim();
                if (err) {
                    results.push({ id, name: BLOATWARE_BY_ID[id].name, status: 'error', message: String(stderr || err.message || 'Erro ao remover').trim().slice(0, 180) });
                } else if (out.includes('NOT_FOUND')) {
                    results.push({ id, name: BLOATWARE_BY_ID[id].name, status: 'not_found', message: 'Não estava instalado.' });
                } else {
                    results.push({ id, name: BLOATWARE_BY_ID[id].name, status: 'removed', message: 'Removido (pode ser reinstalado pela Microsoft Store).' });
                }
                runNext(idx + 1);
            }
        );
    };
    runNext(0);
});

// Lista fechada segura do WinGet App Hub: 16 utilitarios oficiais (Criador, Dev, Gamer, Diagnostico).
const WINGET_CATALOG = Object.freeze([
    Object.freeze({ id: 'OBSProject.OBSStudio', name: 'OBS Studio', category: 'Criador' }),
    Object.freeze({ id: 'VideoLAN.VLC', name: 'VLC Media Player', category: 'Criador' }),
    Object.freeze({ id: 'HandBrake.HandBrake', name: 'HandBrake', category: 'Criador' }),
    Object.freeze({ id: 'ShareX.ShareX', name: 'ShareX', category: 'Criador' }),
    Object.freeze({ id: 'Git.Git', name: 'Git for Windows', category: 'Dev' }),
    Object.freeze({ id: 'Microsoft.VisualStudioCode', name: 'Visual Studio Code', category: 'Dev' }),
    Object.freeze({ id: 'OpenJS.NodeJS.LTS', name: 'Node.js LTS', category: 'Dev' }),
    Object.freeze({ id: 'Python.Python.3.12', name: 'Python 3.12', category: 'Dev' }),
    Object.freeze({ id: 'Microsoft.WindowsTerminal', name: 'Windows Terminal', category: 'Dev' }),
    Object.freeze({ id: 'Docker.DockerDesktop', name: 'Docker Desktop', category: 'Dev' }),
    Object.freeze({ id: 'Valve.Steam', name: 'Steam', category: 'Jogos' }),
    Object.freeze({ id: 'Discord.Discord', name: 'Discord', category: 'Jogos' }),
    Object.freeze({ id: '7zip.7zip', name: '7-Zip', category: 'Utilidades' }),
    Object.freeze({ id: 'REALiX.HWiNFO', name: 'HWiNFO64', category: 'Diagnóstico' }),
    Object.freeze({ id: 'CrystalDewWorld.CrystalDiskInfo', name: 'CrystalDiskInfo', category: 'Diagnóstico' }),
    Object.freeze({ id: 'Mozilla.Firefox', name: 'Mozilla Firefox', category: 'Utilidades' })
]);
const WINGET_BY_ID = Object.freeze(Object.fromEntries(WINGET_CATALOG.map(a => [a.id, a])));

// Somente leitura: verifica se winget.exe esta disponivel e quais apps da lista fechada estao instalados.
app.get('/winget', (req, res) => {
    if (DEMO_DIR) {
        const demoInst = new Set(['OBSProject.OBSStudio', 'Git.Git', 'Microsoft.VisualStudioCode', 'OpenJS.NodeJS.LTS', '7zip.7zip']);
        return res.json({
            demo: true,
            available: true,
            version: 'v1.9-demo',
            apps: WINGET_CATALOG.map(a => Object.assign({}, a, { installed: demoInst.has(a.id) }))
        });
    }
    execFile('winget.exe', ['--version'], { windowsHide: true, timeout: 10000 }, (vErr, vOut) => {
        if (vErr) {
            return res.json({
                demo: false,
                available: false,
                version: '',
                apps: WINGET_CATALOG.map(a => Object.assign({}, a, { installed: false }))
            });
        }
        const version = String(vOut || '').trim().split(/\r?\n/)[0] || 'winget';
        execFile('winget.exe', ['list', '--disable-interactivity'], { windowsHide: true, timeout: 25000, maxBuffer: 6 * 1024 * 1024 }, (lErr, lOut) => {
            const text = String(lOut || '');
            res.json({
                demo: false,
                available: true,
                version,
                apps: WINGET_CATALOG.map(a => Object.assign({}, a, { installed: !lErr && text.includes(a.id) }))
            });
        });
    });
});

// Instala pacotes da lista fechada WINGET_CATALOG ou roda winget upgrade --all (zero shell interpolation).
app.post('/winget', (req, res) => {
    const action = req.body && typeof req.body.action === 'string' ? req.body.action : '';
    if (action !== 'install' && action !== 'upgrade_all') {
        return res.status(400).json({ ok: false, error: 'Ação WinGet desconhecida.' });
    }
    const dryRun = DEMO_DIR ? true : (req.body.dryRun === true);
    if (action === 'upgrade_all') {
        if (dryRun) {
            return res.json({ ok: true, dryRun: true, action, output: 'Simulação: winget upgrade --all não foi executado.' });
        }
        if (busy) return res.status(409).json({ ok: false, error: 'Já existe uma execução em andamento.' });
        busy = true;
        execFile('winget.exe', ['upgrade', '--all', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity'],
            { windowsHide: true, timeout: 15 * 60 * 1000, maxBuffer: 8 * 1024 * 1024 },
            (err, stdout, stderr) => {
                release();
                const out = [String(stdout || '').trim(), String(stderr || '').trim()].filter(Boolean).join('\n').slice(-4000);
                res.json({ ok: !err, dryRun: false, action, output: out || (err ? 'Erro ao atualizar pacotes via WinGet.' : 'Pacotes verificados.') });
            }
        );
        return;
    }

    const requested = req.body && Array.isArray(req.body.packages) ? req.body.packages : null;
    if (!requested || requested.length === 0) {
        return res.status(400).json({ ok: false, error: 'Selecione pelo menos um aplicativo para instalar.' });
    }
    const unique = [];
    for (const pkg of requested) {
        if (typeof pkg !== 'string' || !Object.prototype.hasOwnProperty.call(WINGET_BY_ID, pkg)) {
            return res.status(400).json({ ok: false, error: 'Pacote fora da lista fechada WinGet: ' + String(pkg) });
        }
        if (!unique.includes(pkg)) unique.push(pkg);
    }
    if (dryRun) {
        return res.json({
            ok: true,
            dryRun: true,
            action,
            results: unique.map(id => ({ id, name: WINGET_BY_ID[id].name, status: 'simulated', message: 'Simulação: nenhum pacote foi instalado.' }))
        });
    }
    if (busy) return res.status(409).json({ ok: false, error: 'Já existe uma execução em andamento.' });
    busy = true;
    const results = [];
    const runNext = (idx) => {
        if (idx >= unique.length) {
            release();
            return res.json({ ok: true, dryRun: false, action, results });
        }
        const id = unique[idx];
        execFile('winget.exe', ['install', '--id', id, '-e', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity'],
            { windowsHide: true, timeout: 5 * 60 * 1000, maxBuffer: 4 * 1024 * 1024 },
            (err, stdout, stderr) => {
                const msg = String(stdout || stderr || '').trim().split(/\r?\n/).filter(Boolean).slice(-2).join(' ').slice(0, 180);
                results.push({ id, name: WINGET_BY_ID[id].name, status: err ? 'error' : 'installed', message: msg || (err ? 'Erro na instalação.' : 'Instalado via WinGet.') });
                runNext(idx + 1);
            }
        );
    };
    runNext(0);
});

// ---------- Seletor rapido de DNS (lista fechada segura) ----------
const DNS_PRESETS = Object.freeze({
    dhcp: Object.freeze({ id: 'dhcp', name: 'Automático (DHCP)', servers: Object.freeze([]) }),
    cloudflare: Object.freeze({ id: 'cloudflare', name: 'Cloudflare (1.1.1.1 / 1.0.0.1)', servers: Object.freeze(['1.1.1.1', '1.0.0.1']) }),
    google: Object.freeze({ id: 'google', name: 'Google (8.8.8.8 / 8.8.4.4)', servers: Object.freeze(['8.8.8.8', '8.8.4.4']) }),
    quad9: Object.freeze({ id: 'quad9', name: 'Quad9 (9.9.9.9 / 149.112.112.112)', servers: Object.freeze(['9.9.9.9', '149.112.112.112']) })
});

app.get('/dns', (req, res) => {
    if (DEMO_DIR) {
        return res.json({
            demo: true,
            adapters: [{ name: 'Ethernet', servers: ['1.1.1.1', '1.0.0.1'] }]
        });
    }
    const cmd = `$a = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { $s = (Get-DnsClientServerAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses; [ordered]@{ name = $_.Name; servers = @($s) } }); $a | ConvertTo-Json -Compress -Depth 4`;
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', cmd],
        { windowsHide: true, timeout: 15000, maxBuffer: 2 * 1024 * 1024 },
        (err, stdout) => {
            if (err) return res.status(500).json({ error: 'Falha ao ler adaptadores de rede.' });
            let adapters = [];
            try {
                const parsed = JSON.parse(String(stdout || '[]').trim() || '[]');
                adapters = Array.isArray(parsed) ? parsed : (parsed ? [parsed] : []);
            } catch (e) { adapters = []; }
            res.json({ demo: false, adapters });
        }
    );
});

app.post('/dns', (req, res) => {
    const presetId = req.body && typeof req.body.preset === 'string' ? req.body.preset : '';
    if (!Object.prototype.hasOwnProperty.call(DNS_PRESETS, presetId)) {
        return res.status(400).json({ ok: false, error: 'Preset de DNS desconhecido.' });
    }
    const spec = DNS_PRESETS[presetId];
    const dryRun = DEMO_DIR ? true : (req.body.dryRun === true);
    if (dryRun) {
        return res.json({ ok: true, dryRun: true, preset: spec.id, message: `Simulação: DNS seria definido para ${spec.name}.` });
    }
    if (!ELEVATED) {
        return res.status(403).json({ ok: false, error: 'Alterar DNS exige abrir o FrameForge como Administrador.' });
    }
    if (busy) return res.status(409).json({ ok: false, error: 'Já existe uma execução em andamento.' });
    busy = true;
    const cmd = spec.servers.length === 0
        ? `Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ResetServerAddresses -ErrorAction Stop }; 'OK'`
        : `Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ServerAddresses @('${spec.servers.join("','")}') -ErrorAction Stop }; 'OK'`;
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', cmd],
        { windowsHide: true, timeout: 25000, maxBuffer: 2 * 1024 * 1024 },
        (err, stdout, stderr) => {
            release();
            if (err) return res.status(500).json({ ok: false, error: String(stderr || err.message || 'Falha ao aplicar DNS').trim().slice(0, 180) });
            res.json({ ok: true, dryRun: false, preset: spec.id, message: `DNS aplicado: ${spec.name}.` });
        }
    );
});

// ---------- Gerenciador reversivel de Inicializacao do Usuario (HKCU Run <-> DisabledRun) ----------
app.get('/startup-items', (req, res) => {
    if (DEMO_DIR) {
        return res.json({
            demo: true,
            items: [
                { name: 'Discord', command: 'C:\\Users\\Demo\\AppData\\Local\\Discord\\Update.exe', enabled: true },
                { name: 'Spotify', command: 'C:\\Users\\Demo\\AppData\\Roaming\\Spotify\\Spotify.exe', enabled: false }
            ]
        });
    }
    const cmd = `$out = @();
$run = Get-Item -LiteralPath 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run' -ErrorAction SilentlyContinue;
if ($run) { foreach ($n in $run.GetValueNames()) { if ($n) { $out += [ordered]@{ name = $n; command = "$($run.GetValue($n))"; enabled = $true } } } }
$dis = Get-Item -LiteralPath 'HKCU:\\Software\\FrameForge\\DisabledRun' -ErrorAction SilentlyContinue;
if ($dis) { foreach ($n in $dis.GetValueNames()) { if ($n) { $out += [ordered]@{ name = $n; command = "$($dis.GetValue($n))"; enabled = $false } } } }
$out | ConvertTo-Json -Compress -Depth 3`;
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', cmd],
        { windowsHide: true, timeout: 15000, maxBuffer: 2 * 1024 * 1024 },
        (err, stdout) => {
            if (err) return res.status(500).json({ error: 'Falha ao ler itens de inicialização.' });
            let items = [];
            try {
                const parsed = JSON.parse(String(stdout || '[]').trim() || '[]');
                items = Array.isArray(parsed) ? parsed : (parsed ? [parsed] : []);
            } catch (e) { items = []; }
            res.json({ demo: false, items });
        }
    );
});

app.post('/startup-toggle', (req, res) => {
    const name = req.body && typeof req.body.name === 'string' ? req.body.name.trim() : '';
    const enable = req.body && req.body.enable === true;
    if (!name || name.length > 120 || /[\r\n\0]/.test(name)) {
        return res.status(400).json({ ok: false, error: 'Nome de item de inicialização inválido.' });
    }
    const dryRun = DEMO_DIR ? true : (req.body.dryRun === true);
    if (dryRun) {
        return res.json({ ok: true, dryRun: true, name, enabled: enable, message: `Simulação: '${name}' seria ${enable ? 'ativado' : 'desativado'} na inicialização.` });
    }
    if (busy) return res.status(409).json({ ok: false, error: 'Já existe uma execução em andamento.' });
    busy = true;
    const b64Name = Buffer.from(name, 'utf8').toString('base64');
    const cmd = `$name = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String('${b64Name}'));
$runPath = 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run';
$disPath = 'HKCU:\\Software\\FrameForge\\DisabledRun';
$src = if (${enable ? '$true' : '$false'}) { $disPath } else { $runPath };
$dst = if (${enable ? '$true' : '$false'}) { $runPath } else { $disPath };
$item = Get-Item -LiteralPath $src -ErrorAction SilentlyContinue;
if (-not $item -or ($item.GetValueNames() -notcontains $name)) { throw 'Item nao encontrado na chave esperada.' }
$val = $item.GetValue($name);
if (-not (Test-Path -LiteralPath $dst)) { New-Item -Path $dst -Force | Out-Null }
Set-ItemProperty -LiteralPath $dst -Name $name -Value $val -Force;
Remove-ItemProperty -LiteralPath $src -Name $name -Force;
'OK'`;
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', cmd],
        { windowsHide: true, timeout: 15000, maxBuffer: 2 * 1024 * 1024 },
        (err, stdout, stderr) => {
            release();
            if (err) return res.status(500).json({ ok: false, error: String(stderr || err.message || 'Falha ao alternar item').trim().slice(0, 180) });
            res.json({ ok: true, dryRun: false, name, enabled: enable, message: `'${name}' ${enable ? 'reativado' : 'desativado'} na inicialização (reversível).` });
        }
    );
});

// ---------- Limpador seguro de Cache de Shaders (lista fechada: DirectX / NVIDIA / AMD / Steam) ----------
const LOCAL_APP = process.env.LOCALAPPDATA || '';
const SHADER_CACHES = Object.freeze([
    Object.freeze({ id: 'd3ds', name: 'DirectX Shader Cache (Windows)', dir: path.join(LOCAL_APP, 'D3DSCache') }),
    Object.freeze({ id: 'nvidia_dx', name: 'NVIDIA DXCache (PerDriverVersion)', dir: path.join(LOCAL_APP, '..', 'LocalLow', 'NVIDIA', 'PerDriverVersion', 'DXCache') }),
    Object.freeze({ id: 'nvidia_gl', name: 'NVIDIA GLCache (OpenGL / Vulkan)', dir: path.join(LOCAL_APP, 'NVIDIA', 'GLCache') }),
    Object.freeze({ id: 'amd_dx', name: 'AMD Shader Cache (DxCache)', dir: path.join(LOCAL_APP, 'AMD', 'DxCache') }),
    Object.freeze({ id: 'steam_shader', name: 'Steam Shader Pre-Cache', dir: path.join(process.env['ProgramFiles(x86)'] || 'C:\\Program Files (x86)', 'Steam', 'steamapps', 'shadercache') })
]);
const SHADER_BY_ID = Object.freeze(Object.fromEntries(SHADER_CACHES.map(c => [c.id, c])));

function measureDirSafe(dir, limit = 8000) {
    let bytes = 0, files = 0;
    if (!dir || !fs.existsSync(dir)) return { exists: false, sizeMB: 0, files: 0 };
    const stack = [dir];
    while (stack.length > 0 && files < limit) {
        const cur = stack.pop();
        let entries;
        try { entries = fs.readdirSync(cur, { withFileTypes: true }); } catch (e) { continue; }
        for (const ent of entries) {
            if (files >= limit) break;
            const full = path.join(cur, ent.name);
            try {
                if (ent.isDirectory()) stack.push(full);
                else if (ent.isFile()) { bytes += fs.statSync(full).size; files++; }
            } catch (e) {}
        }
    }
    return { exists: true, sizeMB: Math.round((bytes / (1024 * 1024)) * 10) / 10, files };
}

app.get('/shaders', (req, res) => {
    if (DEMO_DIR) {
        return res.json({
            demo: true,
            caches: SHADER_CACHES.map((c, i) => ({ id: c.id, name: c.name, exists: i < 3, sizeMB: i < 3 ? (145.5 - i * 40) : 0, files: i < 3 ? 210 : 0 }))
        });
    }
    res.json({
        demo: false,
        caches: SHADER_CACHES.map(c => Object.assign({ id: c.id, name: c.name }, measureDirSafe(c.dir)))
    });
});

app.post('/shaders', (req, res) => {
    const requested = req.body && Array.isArray(req.body.targets) ? req.body.targets : null;
    if (!requested || requested.length === 0) {
        return res.status(400).json({ ok: false, error: 'Selecione pelo menos um cache de shaders.' });
    }
    const unique = [];
    for (const id of requested) {
        if (typeof id !== 'string' || !Object.prototype.hasOwnProperty.call(SHADER_BY_ID, id)) {
            return res.status(400).json({ ok: false, error: 'Alvo fora da lista fechada de shaders: ' + String(id) });
        }
        if (!unique.includes(id)) unique.push(id);
    }
    const dryRun = DEMO_DIR ? true : (req.body.dryRun === true);
    if (dryRun) {
        return res.json({
            ok: true,
            dryRun: true,
            results: unique.map(id => ({ id, name: SHADER_BY_ID[id].name, removed: 0, skipped: 0, message: 'Simulação: nenhum arquivo de shader foi apagado.' }))
        });
    }
    const results = unique.map(id => {
        const spec = SHADER_BY_ID[id];
        let removed = 0, skipped = 0;
        if (!fs.existsSync(spec.dir)) return { id, name: spec.name, removed: 0, skipped: 0, message: 'Pasta ausente.' };
        const cleanDir = (d, isRoot) => {
            let entries;
            try { entries = fs.readdirSync(d, { withFileTypes: true }); } catch (e) { skipped++; return; }
            for (const ent of entries) {
                const full = path.join(d, ent.name);
                try {
                    if (ent.isDirectory()) { cleanDir(full, false); try { fs.rmdirSync(full); } catch (e) {} }
                    else { fs.unlinkSync(full); removed++; }
                } catch (e) { skipped++; }
            }
        };
        cleanDir(spec.dir, true);
        return { id, name: spec.name, removed, skipped, message: `${removed} arquivo(s) removido(s)${skipped ? `, ${skipped} em uso (mantidos)` : ''}.` };
    });
    res.json({ ok: true, dryRun: false, results });
});

// Benchmark real de latencia dos DNS (Mede antes de mexer) + Flush DNS em 1 clique
app.get('/dns-bench', (req, res) => {
    const targets = [
        { id: 'cloudflare', name: 'Cloudflare', ip: '1.1.1.1' },
        { id: 'google', name: 'Google', ip: '8.8.8.8' },
        { id: 'quad9', name: 'Quad9', ip: '9.9.9.9' }
    ];
    if (DEMO_DIR) {
        return res.json({
            ok: true,
            fastest: 'cloudflare',
            results: [
                { id: 'cloudflare', name: 'Cloudflare', ip: '1.1.1.1', ms: 14 },
                { id: 'google', name: 'Google', ip: '8.8.8.8', ms: 22 },
                { id: 'quad9', name: 'Quad9', ip: '9.9.9.9', ms: 29 }
            ]
        });
    }
    const ps = `$r = @(); foreach ($t in @(@{id='cloudflare';name='Cloudflare';ip='1.1.1.1'},@{id='google';name='Google';ip='8.8.8.8'},@{id='quad9';name='Quad9';ip='9.9.9.9'})) { $p = New-Object System.Net.NetworkInformation.Ping; $vals = @(); 1..2 | ForEach-Object { try { $x = $p.Send($t.ip, 1000); if ($x.Status -eq 'Success') { $vals += [int]$x.RoundtripTime } } catch {} }; $ms = if ($vals.Count -gt 0) { [int][math]::Round(($vals | Measure-Object -Average).Average) } else { $null }; $r += [pscustomobject]@{ id=$t.id; name=$t.name; ip=$t.ip; ms=$ms } }; $r | ConvertTo-Json -Compress`;
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', ps], { timeout: 15000, windowsHide: true }, (err, stdout) => {
        if (err) return res.status(500).json({ ok: false, error: 'Falha ao medir ping dos DNS.' });
        try {
            const parsed = JSON.parse((stdout || '[]').trim());
            const results = Array.isArray(parsed) ? parsed : [parsed];
            const valid = results.filter(x => typeof x.ms === 'number').sort((a, b) => a.ms - b.ms);
            res.json({ ok: true, fastest: valid[0] ? valid[0].id : null, results });
        } catch (e) {
            res.status(500).json({ ok: false, error: 'Resposta inválida do benchmark de DNS.' });
        }
    });
});

app.post('/dns-flush', (req, res) => {
    const dryRun = DEMO_DIR ? true : (req.body && req.body.dryRun === true);
    if (dryRun) return res.json({ ok: true, dryRun: true, message: 'Simulação: executaria ipconfig /flushdns.' });
    execFile('ipconfig.exe', ['/flushdns'], { timeout: 10000, windowsHide: true }, (err) => {
        if (err) return res.status(500).json({ ok: false, error: err.message });
        res.json({ ok: true, dryRun: false, message: 'Cache DNS do Windows limpo com sucesso (ipconfig /flushdns).' });
    });
});

// Perfis de Windows Update (Chris Titus WinUtil style: "Padrao" vs "So Seguranca")
app.get('/wu-policy', (req, res) => {
    if (DEMO_DIR) return res.json({ ok: true, mode: 'default', label: 'Padrão do Windows' });
    const ps = `$p = 'HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate'; $d = 0; if (Test-Path $p) { $v = (Get-ItemProperty -Path $p -Name DeferFeatureUpdatesPeriodInDays -ErrorAction SilentlyContinue).DeferFeatureUpdatesPeriodInDays; if ($v -ge 180) { $d = [int]$v } }; [pscustomobject]@{ mode = if ($d -ge 180) { 'security' } else { 'default' }; deferDays = $d } | ConvertTo-Json -Compress`;
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', ps], { timeout: 8000, windowsHide: true }, (err, stdout) => {
        if (err) return res.json({ ok: true, mode: 'default', deferDays: 0 });
        try {
            const d = JSON.parse((stdout || '{}').trim());
            res.json({ ok: true, mode: d.mode || 'default', deferDays: d.deferDays || 0 });
        } catch (e) { res.json({ ok: true, mode: 'default', deferDays: 0 }); }
    });
});

app.post('/wu-policy', (req, res) => {
    const mode = req.body && req.body.mode;
    if (mode !== 'default' && mode !== 'security') {
        return res.status(400).json({ ok: false, error: 'Modo inválido (use default ou security).' });
    }
    const dryRun = DEMO_DIR ? true : (req.body.dryRun === true);
    if (dryRun) {
        return res.json({
            ok: true,
            dryRun: true,
            mode,
            message: mode === 'security'
                ? 'Simulação: aplicaria política "Só Segurança" (atrasa updates de recurso por 365 dias e mantém patches de segurança + Defender).'
                : 'Simulação: restauraria Windows Update para o padrão da Microsoft.'
        });
    }
    if (!ELEVATED) {
        return res.status(403).json({ ok: false, error: 'Abra o FrameForge em Modo Admin para alterar a política do Windows Update.' });
    }
    const ps = mode === 'security'
        ? `$p='HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate'; New-Item -Path $p -Force | Out-Null; Set-ItemProperty -Path $p -Name DeferFeatureUpdates -Type DWord -Value 1; Set-ItemProperty -Path $p -Name DeferFeatureUpdatesPeriodInDays -Type DWord -Value 365; Set-ItemProperty -Path $p -Name DeferQualityUpdates -Type DWord -Value 1; Set-ItemProperty -Path $p -Name DeferQualityUpdatesPeriodInDays -Type DWord -Value 4`
        : `$p='HKLM:\\SOFTWARE\\Policies\\Microsoft\\Windows\\WindowsUpdate'; if (Test-Path $p) { foreach ($n in @('DeferFeatureUpdates','DeferFeatureUpdatesPeriodInDays','DeferQualityUpdates','DeferQualityUpdatesPeriodInDays')) { Remove-ItemProperty -Path $p -Name $n -ErrorAction SilentlyContinue } }`;
    execFile('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', ps], { timeout: 15000, windowsHide: true }, (err, stdout, stderr) => {
        if (err) return res.status(500).json({ ok: false, error: (stderr || err.message).trim() });
        res.json({
            ok: true,
            dryRun: false,
            mode,
            message: mode === 'security'
                ? 'Perfil "Só Segurança" aplicado (updates de recurso adiados por 365 dias; patches de segurança e Defender mantidos).'
                : 'Política do Windows Update restaurada para o padrão.'
        });
    });
});

// Criar Ponto de Restauracao do Windows (seguro, somente quando elevado ou simulacao)
app.post('/restore-point', (req, res) => {
    const dryRun = DEMO_DIR ? true : (req.body && req.body.dryRun === true);
    if (dryRun) {
        return res.json({ ok: true, dryRun: true, message: 'Simulação: criaria o ponto "FrameForge Pre-Optimization" via Checkpoint-Computer.' });
    }
    if (!ELEVATED) {
        return res.status(403).json({ ok: false, error: 'Abra o FrameForge em Modo Admin para criar um Ponto de Restauração do Windows.' });
    }
    execFile('powershell.exe', [
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
        'Enable-ComputerRestore -Drive "$env:SystemDrive\\" -ErrorAction SilentlyContinue; Checkpoint-Computer -Description "FrameForge Pre-Optimization" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop'
    ], { timeout: 90000, windowsHide: true }, (err, stdout, stderr) => {
        if (err) {
            return res.status(500).json({ ok: false, error: (stderr || err.message || 'Falha ao criar ponto de restauração').trim() });
        }
        res.json({ ok: true, dryRun: false, message: 'Ponto de Restauração "FrameForge Pre-Optimization" criado com sucesso.' });
    });
});

// Reboot endpoint
app.post('/reboot', (req, res) => {
    if (DEMO_DIR) return res.json({ success: false, demo: true });
    execFile('shutdown', ['/r', '/t', '10', '/c', 'Otimização concluída! Reiniciando...'], () => {});
    res.json({ success: true });
});

// Fechar: o lancador chama quando a janela do app e fechada. Com execucao em
// andamento o servidor so sai quando ela terminar.
app.post('/quit', (req, res) => {
    res.json({ ok: true, waiting: busy });
    if (busy) quitWhenIdle = true;
    else setTimeout(() => process.exit(0), 100);
});

// So na interface de loopback: nada da rede local alcanca este servidor.
app.listen(PORT, '127.0.0.1', () => {
    console.log(`FrameForge rodando em http://127.0.0.1:${PORT}${DEMO_DIR ? ' (demonstracao: nada e aplicado)' : ''} (Ctrl+C para parar)`);
});
