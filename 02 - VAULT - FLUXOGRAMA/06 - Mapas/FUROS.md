---
tipo: auditoria
criado: 2026-12-12
segredos: nenhum (só nomes de variáveis)
tags:
  - fluxo-vivo
---

# FUROS

Regra: furo é REGISTRADO aqui, nunca corrigido por quem mapeia. Cada furo tem prioridade, evidência `arquivo:linha`, o que acontece, sugestão e os mapas onde aparece em vermelho (cor 1, ⚠️). Resolvido: trocar o status para `resolvido em <commit>` com a prova, sem apagar.

<!-- modelo:
## F01 Título curto

**Prioridade:** alta  
**Status:** aberto  
**Mapas:** [[01 Nome.canvas|01 Nome]]

**Evidência:**
- `caminho/arquivo.ts:123`

**O que acontece:** ...

**Sugestão (não aplicada):** ...
-->

## F01 App shell fecha o servidor sem POST /quit

**Prioridade:** média  
**Status:** resolvido em cerebro/resolver-56 (commit da entrega desta branch)  
**Mapas:** [[00 Feature journal.canvas|00 Feature journal]] · [[01 Feature app shell.canvas|01 Feature app shell]]

**Evidência:**
- `app-shell/MainWindow.xaml.cs:634` (StopServer: Kill(entireProcessTree: true)) (antes da correção)
- `server.js:992` (/quit espera a execução em andamento com quitWhenIdle)
- `launcher.ps1:77` (o lançador PowerShell chama /quit)

**O que acontece:** fechar a janela do app nativo durante /optimize ou /undo mata o node e o PowerShell no meio; a proteção de /quit só vale para o launcher.ps1.

**Sugestão (não aplicada):** no StopServer, chamar POST /quit (com Origin e X-FrameForge) e só matar a árvore se o servidor não sair.

**Correção:** `app-shell/MainWindow.xaml.cs:620` OnClosing segura o fechamento e chama POST /quit com Origin e X-FrameForge `app-shell/MainWindow.xaml.cs:647`. Se o servidor responde `waiting: true`, pergunta se quer esperar: Sim esconde a janela e espera até 15 min; Não fecha na hora. Ocioso, espera até 5 s. Só depois o OnClosed chama StopServer, que mata a árvore se o node ainda estiver vivo.

**Prova:** `node tests/app-shell-quit.test.js` vermelho antes (4 falhas no contrato do app shell) e verde depois (6 PASS, inclusive servidor real saindo sozinho com o /quit do app shell e recusando /quit sem X-FrameForge). Pendente no Windows: build do app shell e fechar a janela durante otimizar e durante desfazer.

Voltar: [[Home dos Mapas]]
