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

- Nada grava no cérebro sem o botão "gravar selecionados". A IA roda com o MCP do cérebro só de leitura
  (`--allowedTools` com abertas, buscar, ler_nota, quem, ligadas e as de escrita em `--disallowedTools`).
- Nada é enviado pra ninguém, rascunho de cobrança só copia.
- Resolver pendência pede segundo clique.

## Ganchos por URL (testes e automação)

- `pink://abrir?modo=anotar&texto=...&enviar=1&fixo=1`
- `pink://voz-arquivo?caminho=/caminho/audio.m4a`
- `pink://reuniao-arquivo?caminho=/caminho/audio.m4a&notas=...`
- `pink://acao?nome=rascunho&id=<id da pendência>`
- `pink://ilha?expandir=1`
- `pink://foto?janela=painel|ilha&saida=/tmp/x.png`

`fixo=1` segura a barra aberta mesmo sem foco, esc solta.
