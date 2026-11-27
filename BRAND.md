# FrameForge Brand Guidelines (Forge UI v2)

## Identidade

- **Nome:** FrameForge (da casa Forge)
- **Descritor:** Otimizador de Windows para edição de vídeo e transmissão
- **Slogan:** Mede antes de mexer.
- **Licença:** MIT

### Promessa

Lê a máquina antes de mexer, mostra o que vai mudar, mede o antes e o depois e desfaz o que você não quiser.

### Linha estética

**Minimalismo de laudo**: calmo, espaçado, comparativo. Compartilha os mesmos tokens estruturais da família Forge UI v2, com mais respiro entre zonas, linhas de 1 px, números tabulares grandes e a cor forte **Latão** reservada ao que está ligado, ao valor medido e à ação principal.

A identidade anterior (Play Red `#F84768`, Cinema Dark `#0F0F23`, Poppins, Open Sans e o "F" com rastros de velocidade) foi aposentada por prometer velocidade sem medição.

---

## Marca e ícone

- **Símbolo vigente:** letra **F** em Latão (`#E8B931`) dentro de um quadro chanfrado a 45 graus (canto superior esquerdo e inferior direito cortados).
- Sem rastros de velocidade, sem degradê, sem sombra difusa.

---

## Paleta de cores (Forge UI v2)

| Token | Hex | Uso |
|---|---|---|
| `--ink` | `#121110` | Fundo principal (carvão) |
| `--pit` | `#0B0A09` | Rebaixo (poço do interruptor, trilho, área de prévia) |
| `--panel` | `#171513` | Painéis |
| `--control` | `#1C1A17` | Controles em repouso |
| `--raised` | `#24211D` | Controles em hover e face elevada da tecla |
| `--paper` | `#ECE6DA` | Texto principal |
| `--muted` | `#9C9588` | Texto secundário (6,4:1 sobre `--ink`) |
| `--latao` (`--accent`) | `#E8B931` | Cor forte do FrameForge (`--accent-ink: #121110`, 10,4:1) |
| `--ok` | `#8FB573` | Confirmado por leitura / reversível |
| `--warn` | `#E8B931` | Atenção, pulado, aguardando (sempre acompanhado de forma e texto) |
| `--danger` | `#FF6B5A` | Erro, falha, item sem volta |
| `--info` | `#B9C4CC` | Neutro informativo |
| `--hazard-a` / `--hazard-b` | `#2A2622` / `#171513` | Hachura diagonal de 45 graus para itens **Sem volta** |

---

## Tipografia

- **Família única:** `Chakra Petch` (pesos 400, 500, 600, 700), empacotada localmente em `fonts/` (licença SIL OFL).
- **Sem fontes de rede ou CDN:** zero Google Fonts, zero Poppins, zero Open Sans, zero Inter.
- **Números:** sempre `font-variant-numeric: tabular-nums`.
- **Chinês simplificado (`zh-Hans`):** fallback dedicado via `--font-cjk`.

---

## Voz e copy

- Frases curtas, no presente, sem exclamação, sem travessão longo (`—`) e sem emoji.
- Diz primeiro o que **não** foi alterado ("Lendo a máquina. Nada será alterado nesta etapa.").
- Separa **Previsto** de **Medido**; sem leitura real na máquina, exibe `sem medição`.
- Nunca promete ganho percentual ou velocidade sem medição real.
