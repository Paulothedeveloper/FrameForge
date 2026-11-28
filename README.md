# FrameForge v2.5.0

Otimizador de Windows e diagnóstico universal de PC para **edição de vídeo, transmissão, jogos, desenvolvimento e resolução de problemas**. **Mede antes de mexer.**

> Licença **MIT**. Zero promessas de ganho sem medição real. Zero telemetria externa.

## Recursos (v2.5.0)

**App Desktop Nativo (`FrameForge.exe`)**
- Janela desktop nativa em **WPF + WebView2** com ícone Latão (`#E8B931`), barra de título própria Forge UI v2, **abertura animada 60 fps**, servidor local isolado em `127.0.0.1` (porta livre automática, `Origin` + `X-FrameForge: 1`) e **6 idiomas** (`pt-BR`, `en`, `es`, `fr`, `de`, `zh-Hans`).

**Diagnóstico Universal de PC (100 % somente leitura)**
- **Discos e arquivos (`C:`, `D:`, `E:`...):** espaço livre/usado, tipo (NVMe/SSD/HDD), saúde/SMART, espaço recuperável em caches do Windows/apps e top pastas pesadas em cada disco.
- **Memória RAM slot por slot:** fabricante, `PartNumber`, capacidade, MHz nominal vs. configurado, voltagem, DDR4/DDR5, detecção automática de **pentes mistos / XMP instável**, **RAM reservada para hardware**, limite `truncatememory` e correlação com códigos `BugCheck` (BSODs dos últimos 30 dias).
- **Auditoria do Windows e gargalos ao vivo:** GPU/driver/Hz, HAGS, Game DVR, Fast Startup, VBS/HVCI, TRIM, lista nominal de inicialização, serviços-chave, **Top CPU (amostra 750 ms) e RAM em segundo plano** e ranking **"O que está pesando neste PC agora"**.
- **Verificação de segurança (indicadores):** processos com nome de sistema fora de `C:\Windows\`, executáveis sem assinatura em pastas temporárias, tarefas/inicialização suspeitas, exclusões amplas do Defender e alterações no arquivo `hosts`.
- **Exportar laudo completo (`.txt`)** para diagnóstico remoto de qualquer computador.

**Otimização Segura, Simulada e Reversível (22 módulos · 6 presets)**
- **6 Pontos de partida:** Máquina dedicada, Edição de vídeo, Transmissão ao vivo, **Jogos** (`gaming`: Game Mode + MMCSS Tasks\Games), **Desenvolvimento** (`dev`: LongPaths + Modo Desenvolvedor sem mexer em busca/WSL) e Privacidade e limpeza.
- **Lixos do Windows 11 (`win11bloat`):** desliga Widgets, Copilot, anúncios/sugestões no Menu Iniciar e Tela de Bloqueio e gravação em segundo plano do Game Bar — 100 % reversível no diário.
- **Modo Simulação (`-DryRun`) + Prévia antes/depois + Diário auditado com Desfazer por item individual.**
- **Debloat seletivo UWP (lista fechada segura de 14 apps):** nunca toca em Microsoft Store, Calculadora, Fotos, Terminal ou sistema; suporta simulação.
- **Reparo Oficial do Windows (`POST /repair`, allowlist congelada):** `DISM /CheckHealth`, `sfc /scannow`, `ipconfig /flushdns` e `mdsched.exe`.

## Testes (sem elevação, zero alterações no sistema)

```powershell
node tests\model.test.js
node tests\server.test.js
powershell -NoProfile -ExecutionPolicy Bypass -File tests\dryrun.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal.test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\journal-security.test.ps1
```
