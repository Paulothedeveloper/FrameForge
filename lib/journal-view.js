// O que a tela mostra de um diario, e o que a rota de desfazer aceita do
// cliente. Funcoes puras (testadas em tests/server.test.js): nada aqui le
// disco, registro ou rede. O texto devolvido ainda e escapado pela pagina.

// Nome que o lib/journal.ps1 da a um diario: sequencia + data + hora.
const JOURNAL_NAME = /^\d{6}-\d{8}-\d{6}\.json$/;

const REG_LABELS = {
    VisualFXSetting: 'Efeitos visuais do Windows',
    Win32PrioritySeparation: 'Prioridade do programa em primeiro plano',
    SystemResponsiveness: 'Reserva de CPU para tarefas de fundo',
    NetworkThrottlingIndex: 'Limite de rede durante mídia',
    MenuShowDelay: 'Atraso do menu',
    AutoEndTasks: 'Fechar programas travados ao desligar',
    StartupDelayInMSec: 'Atraso dos programas de inicialização',
    HwSchMode: 'Agendamento de GPU por hardware (HAGS)',
    AllowTelemetry: 'Telemetria do Windows',
    Enabled: 'ID de anúncios',
    TailoredExperiencesWithDiagnosticDataEnabled: 'Experiências personalizadas',
    BingSearchEnabled: 'Bing no menu Iniciar',
    CortanaConsent: 'Cortana',
    TcpAckFrequency: 'Confirmação TCP imediata',
    'GPU Priority': 'Prioridade de GPU do perfil multimídia',
    Priority: 'Prioridade de CPU do perfil multimídia',
    GlobalUserDisabled: 'Apps em segundo plano',
    PerfLevelSrc: 'NVIDIA: preferir desempenho',
    PP_GPUPowerPlay: 'AMD: PowerPlay',
    AllowNewsAndInterests: 'Widgets do Windows 11',
    TurnOffWindowsCopilot: 'Windows Copilot',
    'SubscribedContent-338388Enabled': 'Sugestões no Menu Iniciar',
    'SubscribedContent-338389Enabled': 'Dicas e sugestões do Windows',
    SystemPaneSuggestionsEnabled: 'Anúncios no painel do sistema',
    SilentInstalledAppsEnabled: 'Instalação silenciosa de apps patrocinados',
    SoftLandingEnabled: 'Dicas na Tela de Bloqueio',
    GameDVR_Enabled: 'Gravação em segundo plano (Game DVR)',
    AppCaptureEnabled: 'Captura de fundo do Game Bar',
    AutoGameModeEnabled: 'Modo de Jogo do Windows',
    'Scheduling Category': 'Categoria de agendamento (Jogos)',
    'SFIO Priority': 'Prioridade de E/S (Jogos)',
    LongPathsEnabled: 'Caminhos longos NTFS (LongPaths)',
    AllowDevelopmentWithoutDevLicense: 'Modo Desenvolvedor do Windows',
    DisableAIDataAnalysis: 'Windows Recall (captura de IA)',
    ExcludeWUDriversInQualityUpdate: 'Bloquear drivers automáticos no Windows Update',
    EnableActivityFeed: 'Histórico de atividades (Timeline)',
    PublishUserActivities: 'Publicação de atividades do usuário',
    UploadUserActivities: 'Envio de atividades para a nuvem',
    Start_TrackProgs: 'Rastreamento de abertura de apps no Iniciar',
    RestrictImplicitInkCollection: 'Coleta implícita de tinta/escrita',
    RestrictImplicitTextCollection: 'Coleta implícita de digitação',
    NumberOfSIUFInPeriod: 'Frequência de pedidos de feedback',
    HideFileExt: 'Ocultar extensões de arquivos conhecidos',
    Hidden: 'Exibição de arquivos ocultos',
    LaunchTo: 'Pasta inicial do Explorador de Arquivos',
    TaskbarDa: 'Botão Widgets na barra de tarefas',
    ShowTaskViewButton: 'Botão Visão de Tarefas na barra',
    DisableSearchBoxSuggestions: 'Sugestões web na caixa de busca',
    NonBestEffortLimit: 'Reserva de banda QoS (%)',
    DODownloadMode: 'Otimização de Entrega P2P (Windows Update)',
    MaxCacheTtl: 'Tempo de cache DNS local (s)',
    MouseSpeed: 'Aceleração do ponteiro do mouse',
    MouseThreshold1: 'Limiar 1 de aceleração do mouse',
    MouseThreshold2: 'Limiar 2 de aceleração do mouse',
    Flags: 'Atalhos de acessibilidade do teclado'
};
const REG_UNITS = { MenuShowDelay: ' ms', StartupDelayInMSec: ' ms' };

const POWER_LABELS = {
    VIDEOIDLE: 'Desligar a tela (na tomada)',
    DISKIDLE: 'Desligar o disco (na tomada)',
    STANDBYIDLE: 'Suspender (na tomada)',
    PROCTHROTTLEMAX: 'Estado máximo do processador (na tomada)'
};
const POWER_SCHEMES = {
    '381b4222-f694-41f0-9685-ff5bb260df2e': 'Equilibrado',
    '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c': 'Alto desempenho',
    'a1841308-3541-4fab-bc81-f71556f20b4a': 'Economia de energia'
};
const START_TYPES = { Automatic: 'Automático', Manual: 'Manual', Disabled: 'Desativado' };
const TASK_STATES = { Ready: 'Ativa', Running: 'Em execução', Queued: 'Na fila', Disabled: 'Desativada', Absent: 'Não existia' };

const text = (v) => (v === null || v === undefined ? '' : String(v));

function regValue(state, name) {
    if (!state || state.exists === null || state.exists === undefined) return 'não foi possível ler';
    if (!state.exists) return 'não existia';
    let v = state.value;
    if (Array.isArray(v)) v = v.join(' ');
    if (state.kind === 'DWord' && (v === -1 || v === 4294967295)) return '0xFFFFFFFF';
    return text(v) + (REG_UNITS[name] || '');
}

function seconds(v) {
    if (typeof v !== 'number') return text(v);
    if (v === 0) return 'nunca';
    if (v % 3600 === 0) return (v / 3600) + ' h';
    if (v % 60 === 0) return (v / 60) + ' min';
    return v + ' s';
}

// Uma entrada do diario (ou um item relatado durante a execucao) em palavras.
function viewEntry(e, index) {
    e = e || {};
    const type = text(e.type);
    const target = text(e.target);
    const v = { index, module: text(e.module), type, title: target, from: '', to: '', note: '' };

    if (type === 'reg') {
        const name = text(e.name) || target.slice(target.lastIndexOf('\\') + 1);
        const isRun = /\\CurrentVersion\\Run\\[^\\]+$/i.test(target);
        v.title = isRun ? 'Inicialização: ' + name : (REG_LABELS[name] || name);
        v.detail = target;
        v.from = regValue(e.before, name);
        v.to = e.after && e.after.exists === false ? 'removido' : regValue(e.after, name);
    } else if (type === 'service') {
        const b = e.before || {};
        v.title = 'Serviço ' + target;
        v.from = (START_TYPES[b.startType] || text(b.startType)) + (b.delayedAutostart === 1 ? ' (início atrasado)' : '');
        v.to = START_TYPES[(e.after || {}).startType] || text((e.after || {}).startType);
    } else if (type === 'servicestop') {
        v.title = 'Serviço ' + target;
        v.from = 'Em execução';
        v.to = 'Parado';
    } else if (type === 'power') {
        const fmt = target === 'PROCTHROTTLEMAX' ? (n) => text(n) + ' %' : seconds;
        v.title = POWER_LABELS[target] || target;
        v.from = fmt((e.before || {}).ac);
        v.to = fmt((e.after || {}).ac);
    } else if (type === 'powerscheme') {
        const plan = (g) => POWER_SCHEMES[text(g).toLowerCase()] || 'Plano personalizado (' + text(g).slice(0, 8) + ')';
        v.title = 'Plano de energia';
        v.from = plan(e.before);
        v.to = plan(e.after);
    } else if (type === 'hibernate') {
        v.title = 'Hibernação';
        v.from = e.before ? 'Ligada' : 'Desligada';
        v.to = e.after ? 'Ligada' : 'Desligada';
    } else if (type === 'task') {
        v.title = 'Tarefa ' + target.slice(target.lastIndexOf('\\') + 1);
        v.detail = target;
        v.from = TASK_STATES[e.before] || text(e.before);
        v.to = e.after === 'Ready' && e.before === 'Absent' ? 'Criada' : (TASK_STATES[e.after] || text(e.after));
    } else {
        // manual (limpeza, netsh, bcdedit...) ou tipo desconhecido: sem volta automatica.
        v.note = text(e.manual);
    }

    const manual = type === 'manual' || e.reversible === false || !['reg', 'service', 'servicestop', 'power', 'powerscheme', 'hibernate', 'task'].includes(type);
    v.undo = manual ? 'manual' : 'auto';
    if (e.failed) { v.state = 'falhou'; v.note = text(e.error) || v.note; }
    else if (manual) v.state = 'semvolta';
    else v.state = e.undone ? 'desfeito' : 'pendente';
    return v;
}

// "000012-20261122-153000.json" -> { seq: 12, when: "22/11/2026 15:30" }
function runInfo(name) {
    const m = /^(\d{6})-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})\.json$/.exec(name);
    if (!m) return null;
    return { seq: Number(m[1]), when: `${m[4]}/${m[3]}/${m[2]} ${m[5]}:${m[6]}` };
}

// files: [{ name, doc }] em qualquer ordem. Devolve as execucoes da mais nova
// para a mais antiga. Um item pendente cujo alvo tem mudanca pendente mais nova
// (mesma regra do Undo-Journal) vem com blockedBy: so desfaz depois da outra.
function viewRuns(files) {
    const runs = files
        .filter(f => f && JOURNAL_NAME.test(f.name))
        .sort((a, b) => (a.name < b.name ? 1 : -1))
        .map(f => {
            const info = runInfo(f.name);
            const entries = f.doc && Array.isArray(f.doc.entries) ? f.doc.entries : null;
            return {
                file: f.name, seq: info.seq, when: info.when,
                unreadable: entries === null,
                entries: (entries || []).map((e, i) => viewEntry(e, i))
            };
        });
    const newer = new Map(); // "tipo|alvo" -> rotulo da execucao mais nova que ainda mexe nele
    for (const run of runs) {
        const mine = new Map();
        for (let i = run.entries.length - 1; i >= 0; i--) {
            const item = run.entries[i];
            if (item.state !== 'pendente') continue;
            const key = item.type + '|' + (item.detail || item.title);
            if (newer.has(key)) item.blockedBy = 'execução ' + newer.get(key);
            else if (mine.has(key)) item.blockedBy = 'item mais novo desta execução';
            mine.set(key, true);
        }
        for (const key of mine.keys()) newer.set(key, run.seq);
        run.pending = run.entries.filter(x => x.state === 'pendente').length;
    }
    return runs;
}

// O que /undo aceita: nada (desfaz tudo), { journal } (uma execucao) ou
// { journal, index } (um item). journal tem de ser um nome que o proprio
// servidor acabou de listar na pasta do diario; index, um inteiro pequeno.
// Qualquer outra coisa e recusada: um pedido torto nunca vira "desfazer tudo".
function parseUndoRequest(body, names) {
    if (body !== undefined && (body === null || typeof body !== 'object' || Array.isArray(body))) return { ok: false };
    const b = body || {};
    const keys = Object.keys(b);
    if (keys.length === 0) return { ok: true, args: [] };
    if (keys.some(k => k !== 'journal' && k !== 'index')) return { ok: false };
    if (typeof b.journal !== 'string' || !JOURNAL_NAME.test(b.journal) || !names.includes(b.journal)) return { ok: false };
    if (!('index' in b)) return { ok: true, journal: b.journal, args: [] };
    if (!Number.isInteger(b.index) || b.index < 0 || b.index > 99999) return { ok: false };
    return { ok: true, journal: b.journal, args: ['-Entry', String(b.index)] };
}

module.exports = { JOURNAL_NAME, viewEntry, viewRuns, parseUndoRequest };
