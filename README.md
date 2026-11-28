<div align="center">

<img src="docs/showcase/hero-banner.svg" alt="FrameForge — Universal Windows 7/10/11 Optimizer" width="100%"/>

<br/><br/>

[![Version](https://img.shields.io/badge/release-v2.10.0-E8B931?style=for-the-badge)](https://github.com/Paulothedeveloper/FrameForge/releases)
[![OS](https://img.shields.io/badge/Windows-7%20%7C%2010%20%7C%2011-1C1A17?style=for-the-badge&logo=windows&logoColor=ECE6DA)](https://github.com/Paulothedeveloper/FrameForge)
[![Stack](https://img.shields.io/badge/Node.js%20%2B%20PowerShell%20%2B%20WPF-6BD18F?style=for-the-badge)](https://github.com/Paulothedeveloper/FrameForge)
[![License](https://img.shields.io/badge/License-MIT-38BDF8?style=for-the-badge)](LICENSE)

**Otimizador universal e 100% reversível para Windows 7, 10 e 11 — mede o hardware antes de mexer e desfaz qualquer mudança em 1 clique.**  
Funciona em qualquer PC (desktop ou notebook, Intel/AMD/NVIDIA) com adaptação automática à versão do Windows.

[Interface](#-interface-forge-ui-v2) · [Recursos](#-recursos-principais) · [Atalhos](#-atalhos-globais) · [Instalação](#-execução-rápida) · [PredatorForge](https://github.com/Paulothedeveloper/PredatorForge)

</div>

---

## Interface Forge UI v2

<div align="center">
  <img src="docs/showcase/hero.png" alt="Tela inicial do FrameForge" width="94%"/>
</div>

<br/>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/showcase/demo.gif" alt="Demonstração em ação do FrameForge" width="100%"/><br/>
      <sub><b>Fluxo em Ação</b> — Diagnóstico, seleção por categorias e execução controlada</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/showcase/progress.png" alt="Progresso e Diário Reversível" width="100%"/><br/>
      <sub><b>Simulação & Diário</b> — Veja exatamente o que será alterado antes de aplicar</sub>
    </td>
  </tr>
</table>

---

## Recursos Principais

| Módulo | O que entrega |
| :--- | :--- |
| **Mede Antes de Mexer** | Audita CPU, GPU, RAM, discos, versão do Windows (`7/10/11`) e estabilidade (30 dias) em modo 100% somente leitura antes de propor qualquer ajuste. |
| **27 Módulos Reversíveis** | Divididos por categoria (*Desempenho e Rede*, *Jogos e Latência*, *Privacidade e IA*, *Explorer/Win11*, *Dev e Limpeza*), com **Modo Simulação** e **Exportar/Importar Perfil JSON**. |
| **Rollback em 1 Clique** | Toda alteração grava backup validado no **Histórico** local (com allowlist de segurança) para desfazer um item ou uma execução inteira com segurança. |
| **Debloat v2 & WinGet Hub** | 24 apps UWP seguros + opção de remover *Provisioned Packages*, além de hub WinGet com 16 ferramentas oficiais e `winget upgrade --all`. |
| **Rede, Início & Shaders** | Seletor rápido de **DNS** (DHCP / Cloudflare / Google / Quad9), gerenciador reversível de **Inicialização** e limpador seguro de **Cache de Shaders** (DirectX, NVIDIA, AMD, Steam). |
| **Overlay Gamer de FPS** | Overlay nativo MIT sem injeção de DLL (ETW `Microsoft-Windows-DXGI`, seguro para anti-cheat), com **FPS, 1% Low, Frametime, CPU, RAM, Ping**, **Click-Through**, **4 cantos em 1 clique** e Benchmark CSV (`Ctrl+Shift+R`). |
| **Tutorial & Idiomas** | Tutorial interativo de 4 passos na primeira abertura, host WebView2 blindado contra tela preta e **6 idiomas** (`pt-BR`, `en`, `es`, `fr`, `de`, `zh-Hans`). |

---

## Atalhos Globais

| Atalho | Ação |
| :---: | :--- |
| `Ctrl + Shift + F` | Liga / desliga o Overlay Gamer de FPS |
| `Ctrl + Shift + R` | Inicia / para a gravação de Benchmark de FPS em CSV |

---

## Execução Rápida

**Requisitos:** Windows 7, 10 ou 11 (x64) · [Node.js 18+](https://nodejs.org/) · [.NET 8 Desktop Runtime (x64)](https://dotnet.microsoft.com/en-us/download/dotnet/8.0).

```powershell
git clone https://github.com/Paulothedeveloper/FrameForge.git
cd FrameForge
npm install
dotnet build app-shell\FrameForge.csproj -c Release -o app-dist
.\app-dist\FrameForge.exe
```

Ou dê duplo clique em **`EXECUTAR AQUI.bat`** para abrir o aplicativo desktop diretamente.

### Suítes de Teste Automatizadas
```powershell
node --test tests\model.test.js tests\server.test.js
powershell -NoProfile -ExecutionPolicy Bypass -File tests\dryrun.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal-security.test.ps1
```

---

## Família Forge & Licença

- **Projeto irmão:** [**PredatorForge**](https://github.com/Paulothedeveloper/PredatorForge) — Centro de controle nativo para notebooks Acer Predator (GPL-3.0).
- **Licença:** [MIT License](LICENSE).
