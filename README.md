# Pink

Um ratinho na barra de menu do Mac que grava reuniões, anota o que foi combinado e alimenta a memória dos meus agentes de IA.

![A ilha do Pink no topo da tela, com a frase "Esfregando as patinhas..."](.github/assets/ilha.png)

*Ilustração. O Pink de verdade aparece em uma ilha no topo da tela enquanto trabalha.*

## Por que existe

Agente de IA trabalha bem quando sabe das coisas. Quem estava na reunião, o que ficou combinado, o que está atrasado. Eu guardo isso em um cofre de notas no Obsidian, que chamo de cérebro, e todos os meus agentes leem dali.

O gargalo era eu. A conversa acabava, eu abria outra aba e o combinado sumia. O Pink existe para tirar isso da minha cabeça com o mínimo de atrito, e o nome vem daí. Se a memória é o Cérebro, o ajudante é o Pink.

## O que ele faz

- **Fica na barra de menu**, com o número de pendências que estão comigo.
- **Grava reunião** em um gravador com cara de walkie-talkie. Dá para marcar momentos importantes e anotar durante a conversa.
- **Transcreve e monta a ata**, com resumo, decisões e pendências, no formato de cada tipo de reunião (time, cliente, fornecedor, conversa um a um).
- **Aceita nota de voz** por atalho, para quando escrever dá preguiça.
- **Mostra as pendências** separadas entre o que é para hoje, o que é meu e o que está com outras pessoas.
- **Fala igual a um capanga de vilão** enquanto trabalha. "Farejando o cofre...", "Consultando o conselho do mal...", "Mais um segredo no cofre."

## A regra que importa

Nada entra na memória sem revisão.

```
eu falo ──► a IA sugere ──► eu reviso ──► o Pink grava
           (só leitura)    (marco o que vale)
```

A IA lê o cofre, mas não escreve nele. Ela devolve sugestões de fatos e pendências, eu marco o que está certo e aperto o botão. Só então o app grava. Memória errada é pior do que memória vazia, porque no dia seguinte tem um agente cobrando uma promessa que ninguém fez.

Pelo mesmo motivo o Pink não manda mensagem para ninguém, só deixa rascunho copiado. E resolver uma pendência pede um segundo clique.

## Ideias que valem a visita ao código

**Sem IA própria.** O Pink não fala com API nenhuma. Ele chama o [Claude Code](https://claude.com/claude-code) que já está instalado e logado na máquina, em modo não interativo, e lê a resposta em fluxo. Veja `Sources/Pink/IA.swift`.

**Só leitura de verdade.** A chamada à IA lista as ferramentas de consulta ao cofre como permitidas e as de escrita como proibidas. A trava está na chamada, e funciona mesmo que o modelo resolva desobedecer o texto das instruções.

**Um caminho só de escrita.** Todo fato, pendência e ata passa por `Cerebro.swift`, sempre a partir de um botão apertado por uma pessoa.

**Testes sem gastar IA.** Os testes usam respostas gravadas no lugar do modelo e um executor de mentira no lugar do cofre. Rodam em segundos e não dependem de rede. As costuras são `ConsultaIA`, `ExecutorCerebro` e `ServicoTranscricao`.

**Citação conferível.** Quando o Pink responde uma pergunta, ele aponta de quais notas tirou cada coisa. `Resposta.swift` cuida do formato pedido à IA e da leitura dele.

**O desenho é código.** O ratinho é desenhado em SwiftUI a partir das formas de um SVG, para poder mexer cabeça, olho, rabo e patinhas. Veja `PinkDesenho.swift`.

## Antes de tentar rodar

Este é um app pessoal, publicado como referência. Ele foi feito em volta do meu fluxo e depende de peças que não estão aqui.

- **macOS 14 ou mais novo** e as ferramentas de linha de comando do Xcode
- **Claude Code** instalado e logado
- **Um cofre de notas com os scripts do cérebro**, que leem e gravam fatos e pendências. Eles moram no meu cofre e não fazem parte deste repositório
- **Um serviço de transcrição.** Eu uso um servidor próprio. A interface `ServicoTranscricao` existe para trocar por outro, como um Whisper local

Os caminhos do cofre, do Claude e do Python se ajustam nas Preferências. Se você quer algo parecido para você, o caminho mais curto é ler `Cerebro.swift`, ver quais comandos ele espera e escrever os seus.

```bash
./build.sh    # compila, monta o Pink.app, instala em ~/Applications e abre
swift test    # roda os testes
```

## Por dentro

| Arquivo | Papel |
| --- | --- |
| `Cerebro.swift` | Leitura e escrita no cofre |
| `IA.swift` | Chamada ao Claude Code e leitura da resposta em fluxo |
| `Gravador.swift`, `GravadorJanela.swift` | Gravação de áudio e o walkie-talkie |
| `Transcritor.swift` | Envio do áudio para transcrição, com progresso e retomada |
| `Reunioes.swift`, `Revisao.swift` | Da gravação à ata revisada |
| `Pendencias.swift` | A lista do que está comigo e com os outros |
| `Ilha.swift`, `Estado.swift` | A ilha no topo da tela e as frases |
| `Armazem.swift` | O que fica em disco entre uma abertura e outra |

## Como foi feito

Em Swift e SwiftUI, sem dependência externa. O código foi escrito por IA, comigo dirigindo e revisando. A história está em [brennoalves.com/projetos/pink](https://www.brennoalves.com/projetos/pink/).

Os nomes de pessoas e empresas que aparecem nos testes são inventados.

## Licença

[PolyForm Noncommercial 1.0.0](LICENSE.md). Você pode ler, rodar, estudar e adaptar para uso não comercial. Uso comercial não é permitido sem autorização.

Required Notice: Copyright (c) 2026 Brenno Alves (https://www.brennoalves.com)
