const express = require('express');
const { exec, execFile } = require('child_process');
const fs = require('fs');
const path = require('path');
const { checkRequest } = require('./lib/request-guard');

const app = express();
const PORT = process.env.PORT || 3000;

// Lista fechada de opcoes validas — nunca interpolar entrada do cliente
// diretamente numa string de shell. Sem isso, um POST malicioso em /optimize
// podia injetar comandos arbitrarios no PowerShell, que roda como Administrador.
const VALID_OPTIONS = new Set([
    'power', 'hibernation', 'registry', 'services', 'network', 'temp',
    'diskcleanup', 'ssdopt', 'telemetry', 'startup', 'pagefile', 'defender',
    'updates', 'video', 'background', 'boot', 'priority', 'gpu', 'hags'
]);

// Uma execucao elevada por vez: otimizar e desfazer escrevem no mesmo diario.
let busy = false;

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
        (err) => { clearTimeout(timer); done(err, timedOut); });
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
app.use(express.static(__dirname));

// Deteccao de hardware/apps instalados + perfil da maquina (notebook, log de
// eventos, utilitario do fabricante) e a lista do que sera pulado: so leitura,
// nao precisa de admin, roda assim que a pagina abre (antes mesmo da elevacao
// do servidor). O perfil nunca volta do cliente: o optimizer.ps1 le de novo.
app.get('/hardware', (req, res) => {
    const psCommand = `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${path.join(__dirname, 'hardware-detect.ps1')}"`;
    exec(psCommand, { cwd: __dirname, timeout: 30000, maxBuffer: 2 * 1024 * 1024 }, (err, stdout) => {
        if (err) {
            return res.status(500).json({ error: 'Falha ao detectar hardware' });
        }
        try {
            const data = JSON.parse(stdout.trim());
            res.json(data);
        } catch (e) {
            res.status(500).json({ error: 'Resposta de deteccao invalida' });
        }
    });
});

// Optimization endpoint with Server-Sent Events
app.post('/optimize', (req, res) => {
    const requested = Array.isArray(req.body.options) ? req.body.options : [];
    const options = requested.filter(o => VALID_OPTIONS.has(o));

    if (options.length === 0) {
        return res.status(400).json({ error: 'Nenhuma otimização válida selecionada' });
    }
    if (busy) {
        return res.status(409).json({ error: 'Já existe uma execução em andamento' });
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

    sendEvent({ progress: 0, status: 'Criando ponto de restauração...' });

    const child = runPowerShell(
        [path.join(__dirname, 'optimizer.ps1'), '-Options', options.join(','), '-LogFile', logFile],
        OPTIMIZE_TIMEOUT_MS, (err, timedOut) => finish(err, timedOut));

    let lastReadPos = 0;
    let finished = false;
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
        let endStatus = 'Otimização completa!';
        if (timedOut) endStatus = 'Tempo esgotado: a otimização foi interrompida. O que já foi aplicado está no diário e pode ser desfeito.';
        else if (err) endStatus = `Processo terminou com código ${err.code}`;
        finished = true;
        clearInterval(pollInterval);
        pollLog(); // uma ultima leitura para pegar qualquer linha final

        setTimeout(() => {
            busy = false;
            fs.unlink(logFile, () => {});
            sendEvent({
                progress: 100,
                complete: true,
                status: endStatus,
                results: summary
            });
            res.end();
        }, 400); // da tempo da ultima leitura do arquivo terminar
    }
});

// Desfazer: roda o optimizer.ps1 em modo -Undo, que reverte todas as execucoes
// ainda nao desfeitas, da mais nova a mais antiga. Nenhuma entrada do cliente entra no comando (nem
// caminho de diario, nem modulo): a linha de comando e fixa.
app.post('/undo', (req, res) => {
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

    runPowerShell([path.join(__dirname, 'optimizer.ps1'), '-Undo', '-LogFile', logFile], UNDO_TIMEOUT_MS, (err) => {
        fs.readFile(logFile, 'utf8', (readErr, text) => {
            busy = false;
            fs.unlink(logFile, () => {});
            const lines = (text || '').split('\n')
                .map(l => l.trim().match(/^\[(STATUS|ERROR):(.*)\]$/))
                .filter(Boolean)
                .map(m => (m[1] === 'ERROR' ? 'Erro: ' : '') + m[2]);
            if (err && lines.length === 0) {
                // Sem log = o script nem comecou (#Requires -RunAsAdministrator).
                return res.status(500).json({ error: 'Não foi possível desfazer. O servidor precisa estar rodando como Administrador.' });
            }
            if (err) lines.push('Erro: o desfazer não terminou; rode de novo para concluir.');
            res.json({ ok: !err, lines });
        });
    });
});

// Reboot endpoint
app.post('/reboot', (req, res) => {
    exec('shutdown /r /t 10 /c "Otimização concluída! Reiniciando..."');
    res.json({ success: true });
});

// So na interface de loopback: nada da rede local alcanca este servidor.
app.listen(PORT, '127.0.0.1', () => {
    console.log(`FrameForge rodando em http://localhost:${PORT} (Ctrl+C para parar)`);
});
