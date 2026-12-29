<div align="center">

<img src="docs/showcase/hero-banner.svg" alt="FrameForge — Universal Windows 7/10/11 Optimizer" width="100%"/>

<br/><br/>

# FrameForge

**Otimizador universal e 100% reversível para Windows 7, 10 e 11 — feito para criadores, streamers e gamers.**  
*Mede o hardware antes de mexer, simula antes de aplicar e desfaz qualquer mudança em 1 clique pelo diário local.*

<p>
  <a href="CHANGELOG.md"><img src="https://img.shields.io/badge/release-v3.1.0-E8B931?style=for-the-badge" alt="Release v3.1.0"/></a>
  <img src="https://img.shields.io/badge/Windows-7%20%7C%2010%20%7C%2011-1C1A17?style=for-the-badge&logo=windows&logoColor=ECE6DA" alt="Windows 7/10/11"/>
  <img src="https://img.shields.io/badge/Node.js%20%2B%20PowerShell%20%2B%20WPF-6BD18F?style=for-the-badge" alt="Stack"/>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-38BDF8?style=for-the-badge" alt="MIT License"/></a>
</p>

<p>
  <a href="https://paulocodex.com/frameforge">Página do produto</a> ·
  <a href="#-interface-real-forge-ui-v2">Interface</a> ·
  <a href="#-filosofia-mede-antes-de-mexer">Filosofia</a> ·
  <a href="#-recursos-completos">Recursos</a> ·
  <a href="#-execução-rápida">Instalação</a> ·
  <a href="#-perguntas-frequentes-faq">FAQ</a> ·
  <a href="https://github.com/Paulothedeveloper/PredatorForge">PredatorForge</a>
</p>

</div>

---

## Interface Real (Forge UI v2)

<div align="center">
  <img src="docs/showcase/screen-inicio.png" alt="FrameForge v2.10.0 — Perfil da Máquina" width="96%"/>
  <p><sub><b>Perfil da Máquina (v2.10.0)</b> — Auditoria somente leitura de CPU, GPU, RAM, disco, PageFile, versão do Windows e estabilidade de 30 dias antes de propor qualquer ajuste.</sub></p>
</div>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/showcase/screen-modulos.png" alt="27 Módulos Reversíveis com Filtros e Perfis JSON" width="100%"/><br/>
      <sub><b>27 Módulos Reversíveis</b> — Pontos de partida, categorias, Modo Simulação e Exportar/Importar JSON</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/showcase/screen-desempenho.png" alt="Desempenho ao Vivo e Overlay Gamer de FPS" width="100%"/><br/>
      <sub><b>Desempenho & Overlay FPS</b> — HUD nativo ETW DXGI personalizável com 4 cantos em 1 clique e Benchmark CSV</sub>
    </td>
  </tr>
</table>

<div align="center">
  <img src="docs/showcase/screen-extras.png" alt="Rede, Inicialização Reversível e Limpador de Shaders" width="96%"/>
  <p><sub><b>Rede, Início e Shaders</b> — Seletor rápido de DNS (Cloudflare/Google/Quad9), inicialização reversível e limpeza segura de cache de shaders.</sub></p>
</div>

---

## Filosofia: Mede Antes de Mexer

A maioria dos scripts de "otimização de Windows" aplica centenas de chaves de registro às cegas, sem checar o hardware, sem simulação e sem garantia de volta. O **FrameForge** segue 3 regras rígidas:

| Garantia | Como o FrameForge protege seu Windows |
| :--- | :--- |
| **1. Leitura primeiro** | Audita CPU, GPU, RAM, SSD/HDD, plano de energia, versão do Windows (`7/10/11`) e estabilidade (30 dias) em modo **100% somente leitura**. |
| **2. Simulação (Dry-Run)** | Mostra o plano completo com o que seria alterado ou pulado por segurança antes de tocar em um único byte do sistema. |
| **3. Diário com Allowlist** | Toda mudança reversível grava estado anterior validado em `Histórico`, com **desfazer em 1 clique** (por item ou execução inteira) e proteção contra adulteração. |

---

## Recursos Completos

### 27 Módulos Reversíveis & Perfis JSON
- **Adaptação Multi-Windows (Win 7 / 10 / 11):** detecta automaticamente a família do Windows e pula com segurança módulos exclusivos do Windows 11 em sistemas mais antigos.
- **Categorias & Pontos de Partida:** *Máquina Dedicada*, *Edição de Vídeo*, *Transmissão ao Vivo*, *Jogos*, *Desenvolvimento* e *Privacidade e Limpeza*.
- **Exportar / Importar Perfil JSON:** salve sua combinação exata de módulos e replique em outros computadores.
- **Cobertura Profunda:** planos de energia, MMCSS, prioridade de GPU, `networkpro` (QoS/P2P/DNS), `inputlag` (precisão 1:1 de mouse), `privacydeep`, `win11ai` (Recall + bloqueio de driver de GPU via Windows Update) e `explorer`.

### Debloat v2 & WinGet App Hub
- **24 Apps UWP Seguros:** filtros por categoria + opção de remover *Provisioned Packages* para evitar que aplicativos removidos voltem em novas contas.
- **Hub WinGet Curado:** instalação em 1 clique de 16 ferramentas oficiais para criadores, desenvolvedores e gamers + `winget upgrade --all` com modo simulação.

### Rede, Inicialização & Cache de Shaders
- **Seletor Rápido de DNS:** alterne entre **DHCP**, **Cloudflare (`1.1.1.1`)**, **Google (`8.8.8.8`)** e **Quad9 (`9.9.9.9`)** nos adaptadores ativos.
- **Inicialização Reversível:** desative e reative programas do `HKCU\...\Run` sem perder as entradas originais (`HKCU\Software\FrameForge\DisabledRun`).
- **Limpador Seguro de Cache de Shaders:** mede em MB e limpa apenas os 5 caches permitidos (**DirectX `D3DSCache`**, **NVIDIA `DXCache` e `GLCache`**, **AMD `DxCache`** e **Steam `shadercache`**) com simulação.

### Overlay Gamer de FPS Nativo & Benchmark CSV
- **Zero Injeção de DLL (MIT):** integrado ao shell nativo `.NET 8 WPF` via Windows Kernel ETW (`Microsoft-Windows-DXGI`), seguro para anti-cheats.
- **Personalização Completa (`Ctrl+Shift+F`):** FPS, 1% Low, gráfico de Frametime, CPU %, RAM GB/%, Ping (`1.1.1.1`), **Gamer Pro** / **Barra Compacta**, 5 cores, 3 escalas, opacidade, **Click-Through** e **4 cantos em 1 clique** (ou arraste livre).
- **Benchmark CSV (`Ctrl+Shift+R`):** salva relatórios em `Documentos\FrameForge\Benchmarks\` com FPS Médio, 1% Low, 0.1% Low e P99 ms.

### Estabilidade & Experiência
- **Host WebView2 Blindado:** proteção contra tela preta em Windows 11 / GPUs híbridas (`CalculateNativeWinOcclusion` desativado, recuperação automática em `ProcessFailed` e watchdog do servidor local).
- **Tutorial Interativo & 6 Idiomas:** guia de 4 passos na primeira abertura + botão **Tutorial guiado** no menu lateral, com suporte a `pt-BR`, `en`, `es`, `fr`, `de` e `zh-Hans`.

---

## Atalhos Globais

| Atalho | Ação |
| :---: | :--- |
| `Ctrl + Shift + F` | Liga / desliga o Overlay Gamer de FPS |
| `Ctrl + Shift + R` | Inicia / para a gravação de Benchmark de FPS em CSV |

---

## Execução Rápida

### Requisitos
- **Windows 7, 10 ou 11 (x64)** — compatível com qualquer desktop ou notebook (Intel, AMD, NVIDIA).
- [Node.js 18+](https://nodejs.org/)
- [.NET 8 Desktop Runtime (x64)](https://dotnet.microsoft.com/en-us/download/dotnet/8.0) e WebView2 Runtime (já incluso no Windows 11).

### Instalar como Software Padrão do Windows (`.exe` + Menu Iniciar + Aplicativos Instalados)
```powershell
git clone https://github.com/Paulothedeveloper/FrameForge.git
cd FrameForge
npm install
dotnet build app-shell\FrameForge.csproj -c Release -o app-dist
.\app-dist\FrameForge.exe --install
```

O instalador nativo copia o executável para `%LOCALAPPDATA%\Programs\FrameForge\FrameForge.exe`, cria os atalhos no **Menu Iniciar** e na **Área de Trabalho** e registra o programa em **Configurações → Aplicativos Instalados** do Windows (com desinstalador limpo `--uninstall`). Sem `.bat`, sem janela de PowerShell.

### Suítes de Teste Automatizadas (5 suítes)
```powershell
node --test tests\model.test.js tests\server.test.js
dotnet run --project tests\app-shell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\dryrun.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal-security.test.ps1
```

O runtime do WebView2 sai a cada 2 semanas. A cada release, leia as notas de versão e rode `node tests\webview2.test.js`: ele recusa flag de navegador removida pelo runtime (ex.: `msAbydosHandwritingAttr`, a partir da v159), só aceita as flags já conferidas e confirma que a página que o app abre carrega. Depois abra o FrameForge.exe e confira que não há tela preta.

---

## Perguntas Frequentes (FAQ)

<details>
<summary><b>O FrameForge funciona em qualquer computador?</b></summary>
<br/>
Sim. Ele é 100% independente de marca de notebook ou GPU. Na abertura ele lê seu hardware e a versão do Windows (7, 10 ou 11) e ativa apenas o que faz sentido e é seguro para aquela máquina.
</details>

<details>
<summary><b>Se eu não gostar de alguma otimização, consigo voltar atrás?</b></summary>
<br/>
Sim. Todos os módulos marcados com o selo <b>DESFAZ</b> gravam o estado anterior no <b>Histórico</b> local e podem ser revertidos individualmente ou por execução inteira com 1 clique.
</details>

<details>
<summary><b>O FrameForge envia algum dado do meu PC para a internet?</b></summary>
<br/>
Não. O motor roda 100% localmente em <code>127.0.0.1</code> com proteção estrita de <code>Origin</code>, <code>Host</code> e cabeçalho <code>X-FrameForge</code>. Nenhuma telemetria ou dado pessoal sai da máquina.
</details>

<details>
<summary><b>Como posiciono o Overlay de FPS em outro canto da tela?</b></summary>
<br/>
Na aba <b>Desempenho → Overlay Gamer</b>, clique em <code>Sup. Esq</code>, <code>Sup. Dir</code>, <code>Inf. Esq</code> ou <code>Inf. Dir</code> para mover instantaneamente, ou desligue o <b>Click-Through</b> para arrastar livremente com o mouse.
</details>

---

## Família Forge & Licença

- **Projeto irmão:** [**PredatorForge**](https://github.com/Paulothedeveloper/PredatorForge) — Centro de controle nativo para notebooks Acer Predator (GPL-3.0).
- **Licença:** [MIT License](LICENSE).
