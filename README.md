# <img src="branding/final/frameforge-icon.svg" width="64" height="64" align="left"/> FrameForge

<div align="center">

![Windows](https://img.shields.io/badge/Windows-10%2F11-0078D6?style=for-the-badge&logo=windows&logoColor=white)
![Node.js](https://img.shields.io/badge/Node.js-14+-339933?style=for-the-badge&logo=node.js&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)
![Version](https://img.shields.io/badge/Version-2.1-F84768?style=for-the-badge)

**Professional Windows Optimizer for Video Production**

Forge maximum performance for **CapCut**, **OBS Studio**, **DaVinci Resolve**, **Premiere Pro** and video editing

**18 optimization modules** · **Reads the machine first** · **Per-item change journal and undo** · **Real-time progress**

</div>

---

## Veja em ação

<div align="center">

![Demo: detecção de hardware, preset automático e otimização em tempo real](docs/showcase/demo.gif)

*Da detecção de hardware ao fim da otimização — gravado direto do app rodando.*

</div>

---

## Índice

- [O que é](#o-que-é)
- [Destaques](#destaques)
- [O que é otimizado (18 módulos)](#o-que-é-otimizado-18-módulos)
- [Requisitos](#requisitos)
- [Instalação](#instalação)
- [Como usar](#como-usar)
- [Segurança](#segurança)
- [Como reverter](#como-reverter)
- [FAQ](#faq)
- [Licença](#licença)

---

## O que é

FrameForge é um otimizador de Windows com interface web local, focado em quem edita vídeo ou transmite ao vivo (CapCut, DaVinci Resolve, Premiere Pro, OBS Studio). Ele não aplica a mesma receita em todo PC: lê a máquina antes, pula o que é arriscado para ela, registra cada mudança num diário e desfaz item a item.

## Destaques

- **Lê a máquina antes de mexer** — além de SSD/HDD, RAM, CPU, GPU e editores instalados: notebook ou desktop, na bateria ou não, reinícios inesperados e erros de hardware (WHEA) nos últimos 30 dias, esgotamento de memória virtual, busca do Windows em uso, transparência, hibernação, HAGS e utilitário do fabricante (PredatorSense/NitroSense, Armoury Crate, Lenovo Vantage, MSI Center, Intel DTT). Tudo lido localmente, sem admin; nada sai da máquina
- **Pula o que é arriscado e diz por quê** — a lista do que será pulado aparece na tela antes de aplicar e de novo no resultado
- **Diário de mudanças + desfazer por item** — valor anterior de cada chave de registro, serviço e ajuste de energia gravado em `%ProgramData%\FrameForge\journal\` (pasta em que só Administradores escrevem)
- **Presets** — "Máximo Desempenho", "Edição de Vídeo", "Streaming ao Vivo" e "Privacidade e Essencial"
- **Interface web** com progresso em tempo real via Server-Sent Events
- **Servidor restrito a localhost**, com lista fechada de opções: nenhuma entrada do cliente vira comando

---

## O que é otimizado (18 módulos)

| Módulo | O que faz | Regra por máquina | Desfazer |
|---|---|---|---|
| **Plano de energia** | Seleciona o plano "Alto desempenho"; na tomada (AC): tela, disco e suspensão sem tempo limite, estado máximo do processador em 100% | **Bloqueado** se houve reinício inesperado (Kernel-Power 41) ou evento WHEA em 30 dias. Com utilitário do fabricante presente, só seleciona o plano. Nunca altera os valores de bateria (DC) | Automático |
| **Hibernação** | Desliga a hibernação | Só em desktop; em notebook é pulado | Automático |
| **Registro** | 6 ajustes de responsividade (prioridade de primeiro plano, perfil multimídia, atraso de menu e de inicialização) + efeitos visuais em "melhor desempenho" | Efeitos visuais são pulados se a transparência estiver ligada; quando aplicados, é avisado | Automático |
| **Serviços** | Desabilita 10 serviços (telemetria, Xbox, mapas, fax, demo, registro remoto, carteira) + SysMain em SSD | Busca do Windows (WSearch) só é desabilitada se não estiver em uso. O serviço de relatório de erros do Windows nunca é desabilitado | Automático |
| **Telemetria** | Políticas de telemetria/anúncios e 7 tarefas agendadas de coleta | — | Automático |
| **Windows Update manual** | Serviço em início manual | — | Automático |
| **Inicialização** | Remove do boot apps pesados conhecidos (Teams, Spotify, Discord, Skype, OneDrive, Steam...) | — | Automático (recria a entrada) |
| **Vídeo / Background / GPU** | Prioridade de GPU no perfil multimídia, apps em segundo plano, ajuste por fabricante (NVIDIA/AMD) | — | Automático |
| **Prioridade CapCut/OBS** | Tarefa agendada, rodando como o próprio usuário e sem elevação, que põe CapCut/OBS em prioridade alta a cada 5 min | **Bloqueado** em máquina instável | Automático (remove a tarefa; se já existia uma, restaura a anterior, exceto se ela rodava com privilégio elevado) |
| **Memória virtual** | Garante PageFile **gerenciado pelo sistema**. Nunca fixa tamanho | Não faz nada se já estiver assim | Manual (o diário guarda os tamanhos anteriores) |
| **Rede** | `netsh` TCP (CTCP, ECN, RSS) + `TcpAckFrequency` | — | Registro: automático. `netsh`: manual |
| **Boot** | `bcdedit` timeout 3s, sem animação | — | Manual |
| **Defender** | Exclusões para CapCut e OBS | — | Manual |
| **Armazenamento** | TRIM em SSD (e `DisableLastAccess`) / desfragmentação em HDD | — | Sem volta (nada a desfazer no TRIM) |
| **Temporários** e **Limpeza de disco** | Apaga temporários, lixeira, cache do Update, logs CBS, limpeza de componentes (DISM) | — | **Sem volta** |

**Opção extra, desmarcada por padrão:** *Agendamento de GPU por hardware (HAGS)*. Não entra em nenhum preset nem em "Marcar tudo", porque muda como a VRAM é gerenciada e pode piorar em alguns editores. Desfazer automático.

O que **não** é mais feito em nenhum PC: travar a CPU fora do estado ocioso, manter todos os núcleos sempre acordados (só geravam calor constante), fixar o tamanho do PageFile e desabilitar o relatório de erros do Windows.

Quando uma leitura da máquina falha, o item que depende dela é pulado (lado seguro), não aplicado.

> Dois módulos (limpeza de disco via DISM e exclusões do Defender) são conhecidos por levar mais tempo — a interface avisa quando isso acontece, para não parecer travado.

---

## Requisitos

- **Windows 10** ou **Windows 11**
- **Node.js 14+** ([Download aqui](https://nodejs.org))
- **Permissões de Administrador** (apenas para aplicar as otimizações — a detecção de hardware funciona sem admin)
- **Navegador moderno** (Chrome, Edge, Firefox)

---

## Instalação

### Método 1: Instalação Automática via PowerShell (RECOMENDADO)

**One-liner — Cole no PowerShell como Administrador:**

```powershell
irm https://raw.githubusercontent.com/Paulothedeveloper/FrameForge/main/quick-install.ps1 | iex
```

O instalador vai:
- Verificar e instalar Git e Node.js 14+ (se necessário)
- Clonar o repositório em `%LOCALAPPDATA%\FrameForge`
- Instalar dependências npm automaticamente
- Criar atalho no Desktop e um ponto de restauração do sistema

### Método 2: Instalação Manual

```bash
git clone https://github.com/Paulothedeveloper/FrameForge.git
cd FrameForge
npm install
node server.js
# Acesse: http://localhost:3000
```

Para aplicar otimizações reais, rode `node server.js` numa janela de terminal aberta **como Administrador**.

---

## Como usar

1. Abra `http://localhost:3000` — o hardware e o perfil da máquina são lidos em alguns segundos
2. Confira, no cartão de hardware, os **itens que serão pulados nesta máquina** e o motivo
3. Veja o preset recomendado (ou escolha outro manualmente) e ajuste as opções
4. Na tela **Plano**, clique em **Aplicar o plano** e acompanhe na tela **Execução** o progresso em tempo real; o resultado lista o que foi pulado, o que não tem desfazer automático e o nome do diário
5. Ao final, você decide se quer reiniciar o PC (nunca acontece sozinho)

---

## Segurança

- **Diário por item**: cada mudança é gravada (valor anterior e novo) antes de ser aplicada; o que não dá para ler antes não é alterado (ajustes de energia)
- **Ponto de restauração** antes de cada execução, como rede extra — é tentado com timeout de 20s e a otimização segue mesmo se ele não ficar pronto, então não conte só com ele
- **Servidor só em 127.0.0.1**: não escuta na rede. Host e Origin são conferidos por igualdade exata e todo POST exige um cabeçalho que só a própria página envia; outro site, outro PC da rede ou um programa sem esse cabeçalho recebem 403
- **Lista fechada de opções válidas** no backend — nenhuma entrada do cliente chega a ser executada como comando; a rota de desfazer não recebe parâmetro nenhum
- **Diário tratado como entrada não confiável**: o desfazer roda elevado, então só aceita diário da pasta protegida e confere cada entrada contra uma lista fechada dos alvos que o próprio otimizador altera; o que estiver fora é recusado e reportado
- **Windows Defender permanece ativo** (apenas exclusões para CapCut/OBS são adicionadas)
- **Nenhum programa é desinstalado e nenhum driver é removido.** Os módulos de limpeza apagam arquivos temporários, a lixeira e caches do Windows — isso não tem volta

---

## Como reverter

### 1. Desfazer pelo diário (item a item)

Na interface, clique em **Desfazer otimizações**. Ou, num PowerShell como Administrador, na pasta do FrameForge:

```powershell
.\optimizer.ps1 -Undo                          # desfaz todas as execuções ainda não desfeitas
.\optimizer.ps1 -Undo -Module registry         # só um módulo
.\optimizer.ps1 -Undo -Journal "$env:ProgramData\FrameForge\journal\<arquivo>.json"
```

O desfazer percorre o diário em ordem inversa e restaura: o valor e o tipo anteriores de cada chave de registro (ou remove o valor, se ele não existia), o tipo de inicialização anterior de cada serviço, inclusive o início atrasado (e o inicia de novo se estava rodando), o plano de energia e os índices AC anteriores, a hibernação e a Inicialização Rápida, as chaves de registro que foram criadas (se ficaram vazias), as tarefas agendadas e os itens de inicialização removidos. Um valor que não pôde ser lido antes não é alterado nem apagado. Rodar duas vezes não muda nada na segunda.

O que o desfazer **não** faz, e lista à parte com a instrução manual:

- arquivos apagados pelas limpezas (temporários, lixeira, cache do Update, DISM) — não voltam;
- `netsh`, `bcdedit`, exclusões do Defender, `DisableLastAccess` e o PageFile — o diário guarda o comando ou o caminho para voltar à mão.

O botão desfaz **todas** as execuções ainda não desfeitas, da mais nova para a mais antiga, e mostra quantas foram revertidas: o que volta é o estado de antes da primeira. Para desfazer só uma, use `-Journal`. Otimizações feitas com versões antigas do FrameForge, sem diário (ou com diário em `%LOCALAPPDATA%`), só podem ser revertidas pelo ponto de restauração.

### 2. Ponto de restauração (rede extra)

1. Pressione `Win + R`, digite `rstrui.exe`
2. Escolha o ponto "FrameForge - Antes"
3. Restaure o sistema

### Testar o mecanismo de desfazer

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal-security.test.ps1
node tests\server.test.js
```

Rodam sem admin (o modo de teste do diário se recusa a ligar em processo elevado) e só tocam uma chave de teste em `HKCU:\Software\FrameForgeTest` e pastas temporárias, apagadas no fim.

---

## FAQ

**É seguro usar?** Ele altera configurações do sistema; o que reduz o risco é ler a máquina antes, pular o que não serve para ela, registrar cada mudança e permitir desfazer. Todo o código está neste repositório para auditar.

**Preciso ter CapCut/OBS/DaVinci instalados?** Não. O FrameForge detecta o que você tem e recomenda um preset, mas você pode rodar qualquer módulo mesmo sem esses apps instalados.

**Funciona em notebooks?** Sim, com menos mudanças: a hibernação é mantida, só os valores de energia na tomada são alterados, e com utilitário do fabricante instalado apenas o plano é selecionado.

**Minha máquina está reiniciando sozinha. Posso usar?** Os módulos de energia e de prioridade de CPU ficam bloqueados enquanto houver reinícios inesperados ou eventos WHEA nos últimos 30 dias. Resolva a instabilidade primeiro.

**Posso rodar de novo depois?** Sim, quantas vezes quiser.

---

## Licença

MIT — veja [LICENSE](LICENSE).

## Autor

**Paulothedeveloper** — [@Paulothedeveloper](https://github.com/Paulothedeveloper)

<div align="center">

**FrameForge** — Professional Windows Optimizer

</div>
