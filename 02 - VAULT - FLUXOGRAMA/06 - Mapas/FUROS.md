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
**Status:** aberto  
**Mapas:** [[00 Feature journal.canvas|00 Feature journal]] · [[01 Feature app shell.canvas|01 Feature app shell]]

**Evidência:**
- `app-shell/MainWindow.xaml.cs:635` (StopServer: Kill(entireProcessTree: true))
- `server.js:992` (/quit espera a execução em andamento com quitWhenIdle)
- `launcher.ps1:77` (o lançador PowerShell chama /quit)

**O que acontece:** fechar a janela do app nativo durante /optimize ou /undo mata o node e o PowerShell no meio; a proteção de /quit só vale para o launcher.ps1.

**Sugestão (não aplicada):** no StopServer, chamar POST /quit (com Origin e X-FrameForge) e só matar a árvore se o servidor não sair.

Voltar: [[Home dos Mapas]]
