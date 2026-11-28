// Logica da pagina que nao toca no DOM: catalogo dos modulos (o que cada um faz
// em palavras), pontos de partida, plano (o que roda e o que fica de fora nesta
// maquina), perfil por aplicativo e o estado de uma execucao. Funciona no
// navegador (window.FFModel) e no Node (tests/model.test.js).
(function (root, factory) {
    if (typeof module === 'object' && module.exports) module.exports = factory();
    else root.FFModel = factory();
}(typeof self !== 'undefined' ? self : this, function () {
    'use strict';

    // undo: 'auto' = o diario desfaz sozinho; 'parcial' = parte volta, parte so a mao;
    // 'nenhum' = nao tem volta. optIn: nunca entra em ponto de partida nem em "marcar tudo".
    const MODULES = [
        { id: 'power', title: 'Plano de energia', undo: 'auto',
          what: 'Troca para o plano Alto desempenho. Na tomada, a tela, o disco e o sistema deixam de desligar sozinhos e o processador pode chegar a 100 %. Na bateria nada muda.' },
        { id: 'hibernation', title: 'Hibernação', undo: 'auto',
          what: 'Desliga a hibernação e libera o arquivo hiberfil.sys, que ocupa vários GB. Só em desktop.' },
        { id: 'registry', title: 'Respostas do sistema', undo: 'auto',
          what: 'Dá mais prioridade ao programa em primeiro plano, zera a reserva de CPU para tarefas de fundo e o limite de rede durante mídia, e tira o atraso dos menus e da inicialização.' },
        { id: 'services', title: 'Serviços dispensáveis', undo: 'auto',
          what: 'Desativa telemetria, Xbox, mapas, fax, demonstração de loja, registro remoto e carteira. A busca do Windows e o SysMain só entram se a máquina permitir.' },
        { id: 'network', title: 'Rede para transmissão', undo: 'parcial',
          what: 'Ajusta o TCP (autoajuste, CTCP, RSS, ECN) e a confirmação imediata de pacotes. Os comandos netsh não têm volta automática; o diário guarda o comando para voltar à mão.' },
        { id: 'temp', title: 'Arquivos temporários', undo: 'nenhum',
          what: 'Apaga o conteúdo das pastas temporárias do usuário e do Windows. O que for apagado não volta.' },
        { id: 'diskcleanup', title: 'Limpeza profunda de disco', undo: 'nenhum',
          what: 'Esvazia a lixeira, o cache do Windows Update e os logs do CBS, e roda a limpeza de componentes (DISM). Pode levar vários minutos e não tem volta.' },
        { id: 'ssdopt', title: 'Armazenamento', undo: 'nenhum',
          what: 'SSD: executa o TRIM e para de gravar o horário do último acesso. HDD: desfragmenta. Nenhum dos dois tem o que desfazer.' },
        { id: 'telemetry', title: 'Telemetria e rastreamento', undo: 'auto',
          what: 'Reduz a coleta de dados do Windows, o ID de publicidade, as experiências personalizadas, o Bing no menu Iniciar e desativa as tarefas de telemetria.' },
        { id: 'startup', title: 'Inicialização', undo: 'auto',
          what: 'Tira da inicialização do usuário programas pesados conhecidos. O comando original fica no diário e volta ao desfazer.' },
        { id: 'pagefile', title: 'Memória virtual', undo: 'parcial',
          what: 'Confere se o arquivo de paginação é gerenciado pelo Windows e, se estiver com tamanho fixo, devolve ao sistema. Nunca fixa um tamanho.' },
        { id: 'defender', title: 'Exclusões do Defender', undo: 'nenhum',
          what: 'Tira as pastas e os processos do CapCut e do OBS da varredura em tempo real. Para remover, o diário traz o comando.' },
        { id: 'updates', title: 'Windows Update manual', undo: 'auto',
          what: 'Deixa o serviço do Windows Update em modo manual: você decide quando atualizar.' },
        { id: 'video', title: 'Perfil multimídia', undo: 'auto',
          what: 'Sobe a prioridade de GPU e de CPU do perfil de áudio profissional que editores e transmissão usam.' },
        { id: 'background', title: 'Apps em segundo plano', undo: 'auto',
          what: 'Impede que apps da Loja rodem em segundo plano e gastem CPU e memória.' },
        { id: 'boot', title: 'Tempo de boot', undo: 'nenhum',
          what: 'Reduz o menu de boot a 3 segundos e desliga o logo de inicialização. Os comandos bcdedit não têm volta automática; o diário guarda o comando.' },
        { id: 'priority', title: 'Prioridade do CapCut e do OBS', undo: 'parcial',
          what: 'Cria uma tarefa que, a cada 5 minutos, põe o CapCut e o OBS em prioridade alta. A tarefa volta ao desfazer; o arquivo do script fica.' },
        { id: 'gpu', title: 'Ajustes por fabricante de GPU', undo: 'auto',
          what: 'NVIDIA: preferir desempenho. AMD: PowerPlay ligado. Intel não tem ajuste público e fica como está.' },
        { id: 'win11bloat', title: 'Lixos do Windows 11', undo: 'auto', cat: 'interface',
          what: 'Desliga Widgets, Copilot, sugestões e anúncios no Menu Iniciar/Tela de Bloqueio e gravação em segundo plano do Game Bar. Tudo volta ao desfazer.' },
        { id: 'win11ai', title: 'IA, Recall e drivers do Update', undo: 'auto', cat: 'privacy',
          what: 'Desativa a captura de tela do Windows Recall (DisableAIDataAnalysis) e impede o Windows Update de sobrescrever drivers de GPU silenciosamente.' },
        { id: 'privacydeep', title: 'Privacidade profunda do Windows', undo: 'auto', cat: 'privacy',
          what: 'Desliga histórico de atividades (Timeline), rastreamento de abertura de apps, personalização de digitação/tinta e pedidos de feedback. Funciona no Win 7, 10 e 11.' },
        { id: 'explorer', title: 'Explorer e interface produtiva', undo: 'auto', cat: 'interface',
          what: 'Mostra extensões de arquivo e itens ocultos, abre o Explorer direto em Este Computador, remove sugestões web da busca e limpa botões extras da barra. Win 7, 10 e 11.' },
        { id: 'networkpro', title: 'Rede avançada e QoS', undo: 'auto', cat: 'performance',
          what: 'Zera a reserva de 20 % de banda do QoS, desativa o upload P2P do Windows Update (Delivery Optimization) e amplia o cache local de DNS. Win 7, 10 e 11.' },
        { id: 'inputlag', title: 'Mouse 1:1 e atalhos de acessibilidade', undo: 'auto', cat: 'gaming',
          what: 'Remove a aceleração do ponteiro do mouse para precisão 1:1 em jogos e edição e desliga os popups de Teclas de Aderência, Alternância e Filtragem. Win 7, 10 e 11.' },
        { id: 'gaming', title: 'Otimização para jogos', undo: 'auto', cat: 'gaming',
          what: 'Ativa o Modo de Jogo do Windows e define prioridade alta de GPU, CPU, agendamento e E/S para o perfil multimídia de jogos. Tudo volta ao desfazer.' },
        { id: 'dev', title: 'Ambiente de desenvolvimento', undo: 'auto', cat: 'dev',
          what: 'Ativa caminhos longos (LongPaths) para evitar erro MAX_PATH em node_modules/Git/Rust/.NET e habilita o Modo Desenvolvedor para symlinks sem Admin.' },
        { id: 'hags', title: 'Agendamento de GPU por hardware', undo: 'auto', optIn: true, cat: 'performance',
          what: 'Opcional. Liga o HAGS, que muda o uso de VRAM e pode piorar alguns editores. Só vale depois de reiniciar.' }
    ];
    const BY_ID = Object.fromEntries(MODULES.map(m => [m.id, m]));
    const DEFAULT_ON = MODULES.filter(m => !m.optIn).map(m => m.id);

    const PRESETS = [
        { id: 'max', title: 'Máquina dedicada', desc: 'Todos os ajustes, menos os opcionais. Para um PC usado só para produzir vídeo.', items: DEFAULT_ON },
        { id: 'editing', title: 'Edição de vídeo', desc: 'CapCut, DaVinci Resolve e Premiere. Foco em CPU, disco, interface limpa e drivers estáveis.',
          items: ['power', 'hibernation', 'registry', 'services', 'temp', 'diskcleanup', 'ssdopt', 'pagefile', 'defender', 'video', 'boot', 'gpu', 'win11ai', 'explorer'] },
        { id: 'streaming', title: 'Transmissão ao vivo', desc: 'OBS Studio e transmissão em tempo real. Foco em rede, QoS, GPU e prioridade do processo.',
          items: ['power', 'registry', 'services', 'network', 'networkpro', 'defender', 'video', 'background', 'priority', 'gpu', 'boot'] },
        { id: 'gaming', title: 'Jogos', desc: 'Prioridade de GPU e CPU para jogos, mouse 1:1 sem aceleração, Game Mode, rede/QoS e menos interrupções em segundo plano.',
          items: ['power', 'registry', 'services', 'network', 'networkpro', 'ssdopt', 'background', 'gpu', 'win11bloat', 'win11ai', 'inputlag', 'gaming'] },
        { id: 'dev', title: 'Desenvolvimento', desc: 'Caminhos longos (LongPaths), Modo Desenvolvedor, extensões visíveis no Explorer, disco e rede prontos para compilar.',
          items: ['power', 'registry', 'temp', 'ssdopt', 'pagefile', 'background', 'win11bloat', 'win11ai', 'explorer', 'networkpro', 'dev'] },
        { id: 'privacy', title: 'Privacidade e limpeza', desc: 'Telemetria, Recall/IA, histórico de atividades, lixos do Windows e limpeza profunda sem mexer em drivers.',
          items: ['telemetry', 'win11bloat', 'win11ai', 'privacydeep', 'services', 'updates', 'background', 'temp', 'diskcleanup'] }
    ];

    // Qual ponto de partida combina com os programas instalados. null = nenhum.
    function recommendPreset(apps) {
        if (!apps) return null;
        if (apps.davinci || apps.premiere || apps.capcut) return 'editing';
        if (apps.obs) return 'streaming';
        return null;
    }

    // machine = resposta de /hardware, ou null se a leitura falhou.
    // Devolve, para cada modulo: state 'apply' | 'partial' | 'skip' | 'unread', reason e as
    // linhas parciais. Mesma regra do lib/rules.ps1: item '*' pula o modulo inteiro.
    function buildPlan(machine, selected) {
        const sel = new Set(selected || []);
        const skips = machine && Array.isArray(machine.skips) ? machine.skips : null;
        return MODULES.map(m => {
            const base = { id: m.id, title: m.title, what: m.what, undo: m.undo, optIn: !!m.optIn, selected: sel.has(m.id), state: 'apply', reason: '', parts: [] };
            if (!skips) {
                // Sem leitura: o que depende dela e pulado por seguranca (igual ao optimizer.ps1).
                if (['power', 'hibernation', 'priority'].includes(m.id)) { base.state = 'unread'; base.reason = 'A leitura da máquina falhou, então este módulo é pulado por segurança.'; }
                else if (['services', 'registry'].includes(m.id)) { base.state = 'partial'; base.parts = [{ label: m.id === 'services' ? 'Serviço de busca (WSearch)' : 'Efeitos visuais', reason: 'A leitura falhou; esta parte é pulada por segurança.' }]; }
                return base;
            }
            const mine = skips.filter(s => s.module === m.id);
            const whole = mine.find(s => s.item === '*');
            if (whole) { base.state = 'skip'; base.reason = whole.reason; }
            else if (mine.length) { base.state = 'partial'; base.parts = mine.map(s => ({ label: s.label, reason: s.reason })); }
            return base;
        });
    }

    // Aplicativos de video: o que o FrameForge faz POR eles (dedicated) e o que
    // so vale em geral. Reflete o optimizer.ps1: prioridade e Defender so citam CapCut e OBS.
    const APPS = [
        { id: 'davinci', name: 'DaVinci Resolve', dedicated: [], general: ['power', 'video', 'gpu', 'hags'] },
        { id: 'premiere', name: 'Premiere Pro', dedicated: [], general: ['power', 'video', 'gpu', 'hags'] },
        { id: 'capcut', name: 'CapCut', dedicated: ['defender', 'priority'], general: ['video', 'gpu', 'power'] },
        { id: 'obs', name: 'OBS Studio', dedicated: ['defender', 'priority', 'network'], general: ['video', 'gpu', 'power'] }
    ];

    // profiles = machine.appProfiles ([{id, installed, running, cpuSeconds, memoryMB}] ou null),
    // live = perf.apps ({id: {running, memoryMB}} ou null), plan = buildPlan(...).
    function buildAppProfiles(profiles, live, plan) {
        const state = Object.fromEntries(plan.map(p => [p.id, p]));
        const byId = Object.fromEntries((profiles || []).map(p => [p.id, p]));
        return APPS.map(a => {
            const p = byId[a.id];
            const l = live && live[a.id];
            const running = l ? l.running : (p ? p.running : null);
            const memoryMB = l ? l.memoryMB : (p && p.running ? p.memoryMB : null);
            const view = mods => mods.map(id => ({ id, title: BY_ID[id].title, state: state[id].state, selected: state[id].selected, reason: state[id].reason || (state[id].parts[0] && state[id].parts[0].reason) || '' }));
            return {
                id: a.id, name: a.name,
                installed: p ? p.installed : null,
                running, memoryMB,
                dedicated: view(a.dedicated), general: view(a.general)
            };
        });
    }

    // ---- execucao: eventos do /optimize viram estado ----
    function newRun(dryRun, selected) {
        const modules = {};
        for (const id of selected) modules[id] = 'wait';
        return { dryRun: !!dryRun, running: true, progress: 0, status: '', modules, items: [], notes: [], complete: false, failed: false, error: null };
    }

    function applyEvent(run, ev) {
        const r = Object.assign({}, run, { modules: Object.assign({}, run.modules), items: run.items.slice(), notes: run.notes.slice() });
        if (typeof ev.progress === 'number') r.progress = ev.progress;
        if (typeof ev.status === 'string') r.status = ev.status;
        if (ev.module && ev.state) r.modules[ev.module] = ev.state === 'start' ? 'run' : ev.state;
        if (ev.item) r.items.push(ev.item);
        if (ev.complete) { r.complete = true; r.running = false; r.failed = !!ev.failed; r.notes = Array.isArray(ev.results) ? ev.results.slice() : []; }
        return r;
    }

    return { MODULES, BY_ID, DEFAULT_ON, PRESETS, APPS, recommendPreset, buildPlan, buildAppProfiles, newRun, applyEvent };
}));
