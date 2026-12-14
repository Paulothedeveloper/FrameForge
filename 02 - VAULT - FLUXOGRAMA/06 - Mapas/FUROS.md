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
**Status:** resolvido em `cerebro/resolver-57` (ideia 65; o hash do commit entra na entrega do resolver)  
**Mapas:** [[00 Feature journal.canvas|00 Feature journal]] · [[01 Feature app shell.canvas|01 Feature app shell]]

**Evidência:**
- `app-shell/MainWindow.xaml.cs:634` (StopServer: Kill(entireProcessTree: true))
- `server.js:992` (/quit espera a execução em andamento com quitWhenIdle)
- `launcher.ps1:77` (o lançador PowerShell chama /quit)

**O que acontece:** fechar a janela do app nativo durante /optimize ou /undo mata o node e o PowerShell no meio; a proteção de /quit só vale para o launcher.ps1.

**Sugestão (não aplicada):** no StopServer, chamar POST /quit (com Origin e X-FrameForge) e só matar a árvore se o servidor não sair.

**Correção:** `app-shell/MainWindow.xaml.cs:619` (OnClosing) segura o fechamento, chama POST /quit com Origin e X-FrameForge; se a resposta vem com `waiting: true` (otimização ou desfazer em andamento) pergunta se espera; Sim espera o node sair sozinho por até 20 min, Não fecha na hora. Só depois disso StopServer mata a árvore. /quit sem resposta: mata como antes.

**Prova:** `node tests/server.test.js` com o teste "F01: fechar a janela do app shell pede POST /quit..." vermelho no código antigo e verde no novo; servidor real `node server.js --port 47351` + POST /quit com os cabeçalhos do app shell respondeu `{"ok":true,"waiting":false}` e o node saiu sozinho. Pendente no Windows: compilar o app shell e fechar a janela durante /optimize e /undo (sem dotnet nem PowerShell na VPS).

Voltar: [[Home dos Mapas]]
