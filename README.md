# Pink

App nativo de Mac (Swift, macOS 14+) que conversa com o cérebro do Brenno, o cofre Obsidian em `~/memoria/Memória`.
Especificação em `~/memoria/_fora-do-cofre/pink-app/ESPEC.md`.

## Rodar

```bash
./build.sh            # compila, monta build/Pink.app, assina ad-hoc, instala em ~/Applications e abre
./build.sh --sem-abrir
```

## Peças

- Barra de menu com a silhueta do Pink e o número de pendências abertas.
- Barra de comando em ⌥⇧P, 8 modos (⌘1 a ⌘8, tab troca).
- Nota de voz segurando ⌥⇧V.
- Ilha no topo da tela enquanto o Pink trabalha.
- Modo mascote, preferências em ⌘,.

## Regras

- Nada grava no cérebro sem o botão "gravar selecionados" (ou o botão de um item). A IA roda com o MCP do cérebro só de leitura
  (`--allowedTools` com abertas, buscar, ler_nota, quem, ligadas e as de escrita em `--disallowedTools`).
- Nada é enviado pra ninguém, rascunho de cobrança só copia.
- Resolver pendência pede segundo clique.

## Módulos

- `Cerebro` é o único caminho de escrita no cofre (fatos, pendências, status e atas) e devolve `ResultadoGravacao`,
  sem vazar os códigos de saída do `cerebro.py`. O processo entra pela costura `ExecutorCerebro`.
- `Revisao` é a tela de revisão de um modo de captura. Cada modo (Anotar, Nota de voz, Colar, Reunião) tem a sua.
- `Resposta` é dono do formato das citações pedido à IA (`[[Nome]]` e a linha FONTES) e da leitura dele.
- `ConsultaIA` é a costura da IA: `ClaudeCLI` em produção, replay de stream-json nos testes, os dois pelo `LeitorStream`.
- `PainelModelo` é o dono das operações: cancela a anterior e só a mais recente mexe na tela e na ilha.
- `Estado` só publica a fase; ilha, menu e mascote observam.

## Testes

```bash
swift test
```

## Links pink://

Qualquer página pode abrir um link `pink://`, então por padrão só valem `pink://abrir?modo=anotar` e `pink://pendencias`,
que só abrem a barra. Os ganchos de teste ficam desligados e nenhum grava no cérebro:

```bash
defaults write br.com.f2r.pink ganchosDeTeste -bool true   # liga
defaults delete br.com.f2r.pink ganchosDeTeste             # desliga
```

Com eles ligados: `abrir` aceita `texto`, `enviar=1` e `fixo=1`; `voz-arquivo` e `reuniao-arquivo` (só áudio dentro de
`_fora-do-cofre/audios`); `rascunho?id=`; `ilha?expandir=1`; `tecla?codigo=48`; `foto?janela=painel|ilha&saida=nome.png`
e `diagnostico`. Os dois últimos escrevem só em `$TMPDIR/pink-teste`.
