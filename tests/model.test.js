// Logica da pagina (assets/model.js): catalogo, plano, perfil por aplicativo e
// estado da execucao. Rodar: node tests/model.test.js
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const M = require('../assets/model');

let failures = 0;
function check(name, fn) {
    try { fn(); console.log('PASS  ' + name); }
    catch (e) { failures++; console.log('FAIL  ' + name + '\n      ' + e.message); }
}

check('o catalogo tem exatamente os modulos que o servidor aceita', () => {
    const src = fs.readFileSync(path.join(__dirname, '..', 'server.js'), 'utf8');
    const block = /VALID_OPTIONS = new Set\(\[([\s\S]*?)\]\)/.exec(src)[1];
    const valid = [...block.matchAll(/'([a-z0-9]+)'/g)].map(m => m[1]).sort();
    assert.deepStrictEqual(M.MODULES.map(m => m.id).sort(), valid);
});
check('todo modulo tem titulo, descricao e tipo de volta; sem travessao nem emoji', () => {
    for (const m of M.MODULES) {
        assert.ok(m.title && m.what.length > 30, m.id);
        assert.ok(['auto', 'parcial', 'nenhum'].includes(m.undo), m.id);
        assert.ok(!/[–—]|[\u{1F300}-\u{1FAFF}☀-➿]/u.test(m.title + m.what), m.id);
    }
});
check('pontos de partida so citam modulos reais e o opcional nunca entra', () => {
    for (const p of M.PRESETS) for (const id of p.items) assert.ok(M.BY_ID[id], p.id + ':' + id);
    assert.ok(!M.PRESETS[0].items.includes('hags'));
    assert.strictEqual(M.PRESETS[0].items.length, 26);
    assert.strictEqual(M.recommendPreset({ davinci: true, obs: true }), 'editing');
    assert.strictEqual(M.recommendPreset({ obs: true }), 'streaming');
    assert.strictEqual(M.recommendPreset({}), null);
    assert.strictEqual(M.recommendPreset(null), null);
});

const SKIPS = [
    { module: 'power', item: '*', label: 'Plano de energia', reason: 'Máquina instável' },
    { module: 'priority', item: '*', label: 'Prioridade', reason: 'Máquina instável' },
    { module: 'services', item: 'WSearch', label: 'Serviço de busca (WSearch)', reason: 'Busca em uso' }
];
check('plano: item "*" pula o modulo; item especifico vira parcial; o resto aplica', () => {
    const plan = M.buildPlan({ skips: SKIPS }, ['power', 'services', 'temp']);
    const by = Object.fromEntries(plan.map(p => [p.id, p]));
    assert.strictEqual(by.power.state, 'skip');
    assert.strictEqual(by.power.reason, 'Máquina instável');
    assert.strictEqual(by.services.state, 'partial');
    assert.strictEqual(by.services.parts[0].label, 'Serviço de busca (WSearch)');
    assert.strictEqual(by.temp.state, 'apply');
    assert.strictEqual(by.temp.selected, true);
    assert.strictEqual(by.network.selected, false);
    assert.strictEqual(plan.length, M.MODULES.length);
});
check('plano sem leitura da maquina: o que depende dela e pulado por seguranca', () => {
    const by = Object.fromEntries(M.buildPlan(null, []).map(p => [p.id, p]));
    assert.strictEqual(by.power.state, 'unread');
    assert.strictEqual(by.hibernation.state, 'unread');
    assert.strictEqual(by.priority.state, 'unread');
    assert.strictEqual(by.services.state, 'partial');
    assert.strictEqual(by.registry.state, 'partial');
    assert.strictEqual(by.temp.state, 'apply');
});
check('perfil por aplicativo: instalado/aberto vem da leitura, ao vivo vence; ajuste dedicado so para CapCut e OBS', () => {
    const plan = M.buildPlan({ skips: SKIPS }, M.DEFAULT_ON);
    const profiles = [
        { id: 'davinci', installed: true, running: false, memoryMB: 0 },
        { id: 'obs', installed: true, running: false, memoryMB: 0 }
    ];
    const live = { davinci: { running: true, memoryMB: 6890 }, obs: { running: false, memoryMB: 0 } };
    const apps = Object.fromEntries(M.buildAppProfiles(profiles, live, plan).map(a => [a.id, a]));
    assert.strictEqual(apps.davinci.running, true);
    assert.strictEqual(apps.davinci.memoryMB, 6890);
    assert.deepStrictEqual(apps.davinci.dedicated, []);
    assert.strictEqual(apps.premiere.installed, null);
    assert.deepStrictEqual(apps.obs.dedicated.map(d => d.id), ['defender', 'priority', 'network']);
    assert.strictEqual(apps.obs.dedicated[1].state, 'skip');
    assert.strictEqual(apps.obs.dedicated[1].reason, 'Máquina instável');
    assert.strictEqual(apps.capcut.running, null);
});
check('execucao: eventos do servidor viram estado sem alterar o anterior', () => {
    let run = M.newRun(true, ['power', 'temp']);
    const first = run;
    run = M.applyEvent(run, { module: 'power', state: 'start' });
    run = M.applyEvent(run, { item: { index: 0, title: 'Plano de energia', undo: 'auto' } });
    run = M.applyEvent(run, { module: 'power', state: 'skipped' });
    run = M.applyEvent(run, { progress: 50, status: 'Pulado: plano de energia' });
    assert.deepStrictEqual(first.modules, { power: 'wait', temp: 'wait' });
    assert.deepStrictEqual(run.modules, { power: 'skipped', temp: 'wait' });
    assert.strictEqual(run.items.length, 1);
    assert.strictEqual(run.progress, 50);
    run = M.applyEvent(run, { complete: true, dryRun: true, failed: false, results: ['Pulado: x'] });
    assert.strictEqual(run.running, false);
    assert.strictEqual(run.complete, true);
    assert.deepStrictEqual(run.notes, ['Pulado: x']);
});

check('ico: cabecalho, tamanhos lidos do PNG (256 vira 0) e deslocamentos corretos', () => {
    const { buildIco } = require('../generate-favicon');
    const png = (n) => { const b = Buffer.alloc(40, 7); Buffer.from([0x89, 0x50, 0x4e, 0x47]).copy(b, 0); b.writeUInt32BE(n, 16); b.writeUInt32BE(n, 20); return b; };
    const ico = buildIco([png(16), png(256)]);
    assert.strictEqual(ico.readUInt16LE(2), 1);
    assert.strictEqual(ico.readUInt16LE(4), 2);
    assert.deepStrictEqual([ico[6], ico[22]], [16, 0]);
    assert.strictEqual(ico.readUInt32LE(6 + 12), 38);
    assert.strictEqual(ico.readUInt32LE(22 + 12), 78);
    assert.strictEqual(ico.length, 38 + 80);
    assert.throws(() => buildIco([png(300)]));
});

if (failures) { console.log(failures + ' FALHA(S)'); process.exit(1); }
console.log('TODOS OS TESTES PASSARAM');
