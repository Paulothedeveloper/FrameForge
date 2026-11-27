# FrameForge

**Otimizador de Windows para edição de vídeo e transmissão**

**Mede antes de mexer.** Lê a máquina antes de alterar qualquer configuração, mostra o que vai mudar com prévia e selo de reversibilidade, registra cada alteração no diário e desfaz item a item.

- Licença: **MIT** ([LICENSE](LICENSE))
- Requisitos: Windows 10/11, Node.js 14+, navegador moderno
- Foco: **CapCut**, **OBS Studio**, **DaVinci Resolve**, **Premiere Pro**

---

## O que é

FrameForge é um otimizador de Windows com interface web local (`127.0.0.1`), desenhado no sistema visual **Forge UI v2** (linha *Minimalismo de laudo*: carvão `#121110`, papel `#ECE6DA`, Latão `#E8B931`, fonte local Chakra Petch).

Ele não aplica a mesma receita em todo computador e não afirma percentuais de ganho sem medição real na máquina:

1. **Lê a máquina antes de mexer**: detecta disco (SSD/HDD), RAM, CPU, GPU, editores instalados e abertos, tipo (notebook ou desktop), estado na bateria, reinícios inesperados (Kernel-Power 41) e erros WHEA nos últimos 30 dias, pressão de memória virtual, busca do Windows em uso, transparência, hibernação, HAGS e utilitários de energia do fabricante (PredatorSense, NitroSense, Armoury Crate, Lenovo Vantage, MSI Center, Intel DTT). Tudo lido localmente, sem administrador; nada sai da máquina.
2. **Pula o que é arriscado e diz por quê**: os itens excluídos por segurança aparecem na tela antes de aplicar e no resumo final.
3. **Selo de reversibilidade e prévia antes de aplicar**: cada módulo exibe o selo **Desfaz**, **Parcial** ou **Sem volta** (hachurado) e uma prévia de antes e depois sem alterar o sistema.
4. **Previsto separado de Medido**: durante a execução em tempo real (SSE) e no histórico, o que estava previsto é separado do que foi efetivamente lido na máquina (ou marcado como `sem medição`).
5. **Diário de mudanças e desfazer por item**: o valor anterior de cada chave de registro, serviço, ajuste de energia e tarefa é gravado em `%ProgramData%\FrameForge\journal\`, permitindo desfazer tudo, uma execução ou um único item.
6. **Servidor restrito a localhost**: escuta apenas em `127.0.0.1`, valida `Host`, `Origin` e o cabeçalho `X-FrameForge` em todo `POST`, e usa lista fechada de módulos válidos.

---

## Módulos (18 padrão + 1 opcional)

| Módulo | O que faz | Regra por máquina | Reversibilidade |
|---|---|---|---|
| **Plano de energia** | Seleciona "Alto desempenho"; na tomada (AC): tela, disco e suspensão sem tempo limite, processador até 100 % | Bloqueado se houve Kernel-Power 41 ou WHEA em 30 dias. Com utilitário do fabricante, só seleciona o plano. Nunca altera bateria (DC) | Desfaz |
| **Hibernação** | Desliga a hibernação (`hiberfil.sys`) | Apenas em desktop; pulado em notebook | Desfaz |
| **Respostas do sistema** | Ajustes de registro de responsividade e perfil multimídia | Efeitos visuais são pulados se a transparência estiver ligada | Desfaz |
| **Serviços dispensáveis** | Desativa serviços de telemetria, Xbox, mapas, fax, demo, registro remoto e carteira (+ SysMain em SSD) | WSearch só entra se não estiver em uso; WerSvc nunca é desativado | Desfaz |
| **Telemetria e rastreamento** | Políticas de telemetria/anúncios e 7 tarefas agendadas de coleta | Aplicável | Desfaz |
| **Windows Update manual** | Serviço em início manual | Aplicável | Desfaz |
| **Inicialização** | Remove do boot do usuário programas pesados conhecidos | Aplicável | Desfaz |
| **Perfil multimídia / Background / GPU** | Prioridade de GPU/CPU multimídia, apps em segundo plano, ajuste NVIDIA/AMD | Intel permanece sem alteração | Desfaz |
| **Prioridade CapCut/OBS** | Tarefa agendada do usuário (sem elevação) a cada 5 min | Bloqueado em máquina instável | Parcial |
| **Memória virtual** | Garante PageFile gerenciado pelo sistema (nunca fixa tamanho) | Não altera se já for gerenciado pelo sistema | Parcial |
| **Rede para transmissão** | `netsh` TCP (CTCP, ECN, RSS) e `TcpAckFrequency` | Aplicável | Parcial |
| **Tempo de boot** | `bcdedit` timeout 3 s, sem animação | Aplicável | Sem volta (manual) |
| **Exclusões do Defender** | Exclusões para pastas e processos de CapCut e OBS | Aplicável | Sem volta (manual) |
| **Armazenamento** | TRIM em SSD (`DisableLastAccess`) ou desfragmentação em HDD | Conforme tipo do disco | Sem volta |
| **Arquivos temporários** e **Limpeza profunda de disco** | Apaga temporários, lixeira, cache do Update, logs CBS e limpeza de componentes (DISM) | Aplicável | Sem volta |

**Módulo opcional (desligado por padrão):** *Agendamento de GPU por hardware (HAGS)*. Não entra em nenhum preset nem em "Selecionar padrão", pois altera o gerenciamento de VRAM e pode prejudicar alguns editores. Reversibilidade: **Desfaz**.

O que **nunca** é aplicado: `IDLEDISABLE`, `CPMINCORES`, desativar `WerSvc` ou fixar o tamanho do PageFile.

---

## Instalação e uso

### Instalação manual

```bash
git clone https://github.com/Paulothedeveloper/FrameForge.git
cd FrameForge
npm install
node server.js
# Abra: http://127.0.0.1:3000
```

- **Sem Administrador**: leitura da máquina, desempenho ao vivo, histórico e modo simulação (`-DryRun`) funcionam normalmente sem alterar o sistema.
- **Com Administrador**: permite aplicar o plano real e desfazer itens gravados no diário em `%ProgramData%\FrameForge\journal\`.

### Fluxo na interface

1. **Entrada e Início**: o app lê a máquina localmente e lista hardware, estabilidade e itens pulados por segurança.
2. **Módulos**: escolha um ponto de partida ou ajuste os interruptores I/O individualmente, confira o selo (**Desfaz** / **Parcial** / **Sem volta**) e a **Prévia** de cada item.
3. **Execução**: acompanhe o progresso via SSE, com **Previsto** e **Medido** separados.
4. **Histórico**: compare **Antes** e **Depois** lado a lado e desfaça por item, por execução ou todas as execuções pendentes.
5. **Desempenho e Aplicativos**: acompanhe CPU, RAM, GPU e processos ao vivo (com `sem medição` para qualquer sensor indisponível).

---

## Como reverter

Pela interface na aba **Histórico** (item a item, por execução ou tudo), ou via PowerShell como Administrador na pasta do projeto:

```powershell
.\optimizer.ps1 -Undo
.\optimizer.ps1 -Undo -Module registry
.\optimizer.ps1 -Undo -Journal "$env:ProgramData\FrameForge\journal\<arquivo>.json"
```

Como rede extra, o Windows pode restaurar o ponto de restauração criado antes da execução via `rstrui.exe`.

---

## Testes (sem elevação)

Os testes não alteram configurações reais do Windows (o modo de teste do diário recusa rodar elevado):

```powershell
node tests\model.test.js
node tests\server.test.js
powershell -NoProfile -ExecutionPolicy Bypass -File tests\dryrun.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal-security.test.ps1
```

---

## Documentação visual

- [BRAND.md](BRAND.md): identidade da marca FrameForge (Forge UI v2)
- [DESIGN.md](DESIGN.md): sistema de design, tokens e regras anti-slop

## Licença

MIT. Veja [LICENSE](LICENSE).
