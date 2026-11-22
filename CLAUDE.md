# Regras de entrega deste projeto

Adaptadas de `LEITURA DE MD - REGRAS` (21/11/2026) para um app desktop local, sem contas, sem
servidor publico e sem pagamento. Valem acima de qualquer habito do agente.

## 1. Pronto = evidencia, nunca "os testes passaram"
- Toda afirmacao de que algo funciona vem com a saida do comando, a leitura medida ou a imagem.
- Validar o efeito real (o valor mudou no firmware, no registro, no servico), nao um sinal
  indireto (compilou, arquivo existe, HTTP 200).
- O que nao foi testado e listado como nao testado. Sem "deve funcionar".

## 2. Quem escreve nao e quem aprova
- Toda mudanca de logica passa por um revisor separado que le o codigo, nao o resumo.
- Achado de revisor so vale depois de conferido no codigo.

## 3. Teste antes da implementacao, na logica que decide
- Escrever primeiro o teste que falha. Alvo aqui: as regras de `lib/rules.ps1` (o que pular em cada maquina) e o desfazer de `lib/journal.ps1`.
- Cobertura diz "passou por la"; mutacao diz "perceberia o erro". Nessa logica, rodar teste de
  mutacao (mutacao manual ou Pester com casos invertidos, ja que nao ha ferramenta madura para PowerShell 5.1) e nao aceitar mutante sobrevivente sem justificativa.

## 4. UI: validar o desenho antes de alterar o app
- Mudanca visual comeca por um mock em `docs/ui-validacao/` com numeros reais, mostrado ao dono.
- Todo estado desenhado: normal, vazio, erro, carregando e os estados de seguranca.
- Proibido (sinais de IA): degrade, sombra em repouso, cartao flutuando, cantos muito redondos,
  selo colorido sem funcao, emoji, Inter/Poppins/Bebas, texto generico de marketing.
- Direcao vigente (mock aprovado em 21/11, `PredatorForge/docs/ui-codex/frameforge.html`): carvao #121110,
  papel #ECE6DA, cinza quente #9C9588, uma cor forte (Latao #E8B931); letra Chakra Petch (em `fonts/`, sem rede);
  raios 8 px nos controles, 16 px nos paineis; acao ativa/primaria com cantos chanfrados; aba inclinada nos paineis.
- Medir o layout (1024/1280/1440, conteudo gigante, antes e depois de redimensionar) antes de fechar.

## 5. Seguranca que se aplica a este projeto
- Servidor so em 127.0.0.1, origem conferida, lista fechada de argumentos: nada do cliente vira comando ou caminho.
- Leitura da maquina que falha conta como "pular", nunca como "aplicar".
- Nunca aplicar: `IDLEDISABLE`, `CPMINCORES`, desativar `WerSvc`, pagefile de tamanho fixo.
- Toda mudanca entra no diario antes de ser aplicada; o que nao tem volta e dito na tela.
- O otimizador nunca roda de verdade nesta maquina de desenvolvimento.
- Scan de segredo e de caminho pessoal no diff antes de todo commit.
- Dependencias fixadas em versao exata.

## 6. O que das regras originais NAO se aplica (e por que)
IDOR/RLS, rate limit de login, hash de senha, cookies, webhooks com HMAC, LGPD de cadastro:
este app nao tem usuarios, banco, login nem endpoint publico. Se um dia tiver, a regra volta inteira.

## 7. Nesta maquina
- Nao rodar teste que mexe em ventoinha, perfil, energia ou servico com o DaVinci Resolve aberto.
- Build e instalacao so com o OK do dono.
