# FrameForge Design System (Forge UI v2)

O FrameForge adota o sistema visual **Forge UI v2** na linha **Minimalismo de laudo** (`data-produto="frameforge"`). A especificação canônica de tokens e rubrica vive na documentação de design Forge UI v2.

## 1. Tokens principais

- **Base:** carvão `#121110` (`--ink`), papel `#ECE6DA` (`--paper`), cinza quente `#9C9588` (`--muted`).
- **Superfícies:** `--pit` `#0B0A09`, `--panel` `#171513`, `--control` `#1C1A17`, `--raised` `#24211D`, `--line` `#38332C`, `--stroke` `#514B42`, `--control-stroke` `#716A5E`.
- **Cor forte:** Latão `#E8B931` (`--accent`), pressionado `#C29A22`, texto sobre Latão `#121110` (contraste 10,4:1).
- **Estados:** `--ok` `#8FB573`, `--warn` `#E8B931`, `--danger` `#FF6B5A`, `--info` `#B9C4CC`. Estado nunca é comunicado só por cor (sempre acompanhado de rótulo ou forma distinta).
- **Hachura:** `--hazard-a` `#2A2622` e `--hazard-b` `#171513` (desenhada em SVG para o selo **Sem volta**).

## 2. Forma e componentes obrigatórios

- **Chanfro a 45 graus** (`--cut-s: 6px`, `--cut-m: 12px`, `--cut-l: 22px`) no canto superior esquerdo e inferior direito para ações principais, aba ativa, entrada e resumo dominante.
- **Interruptor físico I/O (`role="switch"`):** todo liga/desliga usa tecla basculante desenhada com marcas `I` e `O`, relevo `--bevel-up`/`--bevel-down`, LED ativo com `--glow-live` e rótulo textual (`Ligado` / `Desligado` / `Pulado`). Distinguível inclusive em tons de cinza.
- **Seletor desenhado (`role="listbox"` e abas segmentadas):** presets e idioma usam dropdown desenhado com `--shadow-float` e teclado (`Escape`), nunca `<select>` nativo.
- **Diálogo modal próprio (`role="dialog"`):** substitui `window.confirm` e `window.alert`.
- **Selo de reversibilidade:** visível antes de aplicar em todo módulo (`Desfaz`, `Parcial` ou `Sem volta` hachurado).
- **Prévia animada:** cada módulo oferece prévia de `Antes` para `Depois` com rótulo `Prévia` e aviso `Nada foi alterado`, respeitando `prefers-reduced-motion: reduce`.

## 3. Tipografia e idiomas

- Fonte local **Chakra Petch** (`fonts/ChakraPetch-*.ttf`, 400/500/600/700, `font-display: block`).
- Suporte a 6 idiomas (`pt-BR`, `en`, `es`, `fr`, `de`, `zh-Hans`) via seletor desenhado, com espaço flexível para textos mais longos (alemão/francês) e fallback CJK para `zh-Hans`.

## 4. Movimento e acessibilidade

- Curvas de tokens (`--e-out`, `--e-in`, `--e-snap`, `--e-std`) e tempos fixos (`70ms` a `400ms`), sempre nomeando propriedades explícitas (zero `transition: all`).
- `prefers-reduced-motion: reduce` zera transições e congela animações mantendo leitura equivalente.
- Contraste WCAG AA, anel de foco duplo (`--focus`) visível em qualquer superfície, alvos mínimos >= 28x28 px e zero rolagem horizontal em 1024, 1280 e 1440 px.

## 5. Proibições estritas (Anti-Design de IA)

- Zero `backdrop-filter` e transparência decorativa.
- Zero degradês decorativos (`linear-gradient`, `radial-gradient`, `conic-gradient`).
- Zero sombras difusas em repouso (apenas `--shadow-float` em menus/diálogos e `--glow-live` no LED de chave ligada).
- Zero emojis, dingbats, travessões longos (`—`), prefixos `//` em títulos ou migalhas `FrameForge / ...`.
- Zero barras coloridas espessas à esquerda de avisos ou cartões.
- Zero controles nativos (`<select>`, `<input type="checkbox">`, `<input type="radio">`, `title=`, `alert`, `confirm`).
- Zero números de ganho inventados: sem leitura real, sempre exibir `sem medição`.
