---
tipo: indice
criado: 2026-12-12
tags:
  - fluxo-vivo
---

# Home dos Mapas: o cérebro de FRAMEFORGE

> **ENTRADA:** cada mapa responde a uma pergunta do processo. Tudo lido do código real, com `arquivo:linha`. Lista de furos em [[FUROS]].

**Ver como fluxograma estilo n8n:** abra `mapa-interativo.html` no navegador.

## Legenda de cores (igual em todos os mapas)

| Cor | Significa |
|---|---|
| 1 vermelho | segredo/credencial OU furo (⚠️) |
| 2 laranja | fonte externa ou aviso (Google, loja, e-mail, push) |
| 3 amarelo | rotina, script ou agendador |
| 4 verde | banco ou dado público |
| 5 ciano | arquivo, Storage ou backup |
| 6 roxo | tela (UI) ou papel (cliente, equipe, dono) |
| sem cor | função ou infraestrutura |

Todo mapa tem as faixas **Exceções** (casos reais de erro do código, com linha) e **Ligações** (mapas vizinhos, FUROS e esta Home).

## Índice

| # | Mapa | Responde |
|---|---|---|
| 00 | [[00 Feature journal.canvas\|Feature journal]] | Motor local (server.js): rotas que a página chama para detectar, otimizar, desfazer e ajustar o Windows |
| 01 | [[01 Feature app shell.canvas\|Feature app shell]] | Janela nativa que sobe o motor local, abre a página e mostra o HUD de FPS |

Voltar: [[Home]]
