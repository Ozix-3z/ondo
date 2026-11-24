# Ondo

**Português** · [English](README.en.md)

Wallpaper animado para macOS 13+: GIF, PNG animado (APNG), WebP, HEIC animado, MP4, MOV e M4V. Fica na barra de menus, sem ícone no Dock. Roda em Apple Silicon e Intel. Segue o idioma do Mac (português ou inglês).

## Instalar

Baixe o `Ondo-X.Y.Z.dmg` das [releases da Ozix](https://github.com/Ozix-3z/releases/releases) e arraste para Aplicativos. Na primeira abertura o macOS avisa que não pode verificar o app (não é notarizado): abra em Ajustes › Privacidade e Segurança › Abrir Mesmo Assim. Depois disso o app se atualiza sozinho (menu › Procurar atualizações…).

## Compilar

Precisa das Command Line Tools ou do Xcode (Swift 5.9+).

```bash
./build.sh
```

Gera `build/Ondo.app` (universal). Assina com o certificado "Ozix Self-Signed" se ele estiver no Keychain, senão ad-hoc.

## Release

Cada push na `main` roda o Release Please (`.github/workflows/release.yml`). Os commits precisam seguir o Conventional Commits (`fix:` → patch, `feat:` → minor, `feat!:` → major); commit fora do padrão não gera versão. O Release Please mantém um PR de release aberto; ao mergear, sai a tag `vX.Y.Z`, e um runner macOS gera o DMG e o `appcast.xml` assinado (`scripts/release.sh`). O código fica privado; o DMG vai para a release `ondo-vX.Y.Z` do repositório público `Ozix-3z/releases` e o appcast para `ondo/appcast.xml` lá, que é o feed do app. Secrets do repo: `SPARKLE_ED_KEY`, `SIGNING_P12`, `SIGNING_P12_PASSWORD` e `RELEASES_TOKEN` (token fine-grained com Contents: escrita só no `Ozix-3z/releases`).

## Usar

Abra o `Ondo.app`. Na primeira vez, uma janela de boas-vindas ajuda a escolher o wallpaper (um arquivo ou uma pasta) e ligar "Abrir no login". Depois, o Ondo fica num ícone na barra de menus. Para escolher o wallpaper:

- **Escolher arquivo…** (⌘O) aplica em todos os monitores.
- Arraste o arquivo para o ícone na barra de menus ou para o ícone do app. Arrastar uma **pasta** para o ícone da barra faz dela a coleção.
- Pelo terminal: `open -a Ondo arquivo.mp4`.

No menu fica o uso do dia a dia:

- **Topo:** o arquivo atual e o estado. Por exemplo, "▶ Tocando" ou "⏸ LG: app em foco".
- **Recentes:** os últimos 8 arquivos, com miniatura. Um clique aplica (também dentro de cada monitor). Arquivos apagados somem da lista sozinhos.
- **Monitores** (com mais de uma tela): um arquivo diferente por monitor, ou "Usar o mesmo dos outros".
- **Remover wallpaper:** desliga sem sair do app e devolve o seu fundo original.
- **Pausar / Continuar** (⌘P). Também dá para pausar e continuar com ⌥-clique no ícone, sem abrir o menu.
- **Preferências…** (⌘,), **Procurar atualizações…**, **Sobre o Ondo** e **Sair**.

O ícone na barra mostra uma onda tocando, ‖ com tudo pausado e uma onda tracejada enquanto um arquivo carrega.

As opções ficam em **Preferências**, cada uma com a explicação ao lado:

- **Geral:** Abrir no login e atualizações automáticas.
- **Exibição:**
  - **Ajuste:** Preencher, Ajustar, Esticar ou Centralizar. Só muda algo visível quando a proporção do arquivo é diferente da tela.
  - **Sincronizar monitores:** monitores com o mesmo arquivo mostram o mesmo quadro. Ao voltar de uma pausa, o monitor entra no ponto em que o outro está.
  - **Tela de bloqueio** (ver abaixo).
- **Coleção:** escolha uma pasta e o Ondo troca o wallpaper sozinho, com crossfade:
  - **A cada intervalo** (5 min a 1 dia), seguindo a ordem dos nomes ou em **ordem aleatória** (embaralhada uma vez por dia);
  - **Ao longo do dia**: divide o dia em partes iguais entre os arquivos, a partir da meia-noite.

  Vale para todos os monitores; monitores com arquivo próprio ficam fixos. As trocas não entram nos Recentes, não acontecem durante pausas (tela bloqueada, repouso…) e escolher um arquivo à mão desliga a coleção. Com a coleção ativa, o menu mostra "Coleção: pasta · 3 de 12" e **Próximo da coleção** (⌘→).
- **Pausas:**
  - **Com app em foco:** só nos monitores onde o app em foco tem janela, em todos, ou nunca. Janelas minimizadas no Stage Manager não contam.
  - **Com vídeo tocando** (ligado): pausa os monitores onde um app está tocando vídeo, como uma live, o YouTube ou uma chamada. Detecta pela trava que o app usa para a tela não apagar enquanto o vídeo roda.
  - **Com música tocando** (desligado): pausa todos os monitores enquanto algum app toca som sem vídeo (Spotify, Música, podcast). Apps que mantêm a saída de áudio sempre aberta, como alguns jogos e apps de chamada, também contam.
  - **Na bateria.**
  - **Com bateria baixa** (desligado): fora da tomada, abaixo de 20%.
  - **Com "Reduzir movimento" ligado** (ligado): segue Ajustes › Acessibilidade › Tela › Reduzir movimento.
  - **Com o Mac quente** (ligado): quando o estado térmico do macOS passa a "sério", ou seja, o Mac já está segurando o desempenho para esfriar.
- **Desempenho:**
  - **Vídeos:** **Quadros por segundo** (15, 24, 30 ou Original; padrão 30) e **Ajustar ao tamanho da tela** (ligado).
  - **Otimizar GIFs grandes** (desligado).
  - O cache das cópias otimizadas.
- **Desempenho** também mostra a CPU média do Ondo, o tempo pausado na última hora e a memória agora.
- **Sobre:** versão e **Copiar diagnóstico** (versão, monitores, opções e as últimas linhas do log, sem caminhos de pasta), para colar num relato de problema.

Detalhes:

- **Pausa automática:** acontece com a tela bloqueada, o monitor ou o Mac em repouso, o protetor de tela, o modo Pouca Energia, ou quando janelas cobrem o monitor. Pausar e voltar desacelera e acelera suavemente, e a troca de arquivo usa crossfade.
- **Vídeos mais leves:** decodificar vídeo custa pixels × quadros por segundo. Quando o vídeo é maior que a tela ou tem mais quadros por segundo que o escolhido, o Ondo toca o original na hora e gera uma vez, em segundo plano, uma cópia sem áudio no tamanho que cobre a maior tela e no fps escolhido (HEVC, ou H.264 em Mac sem encoder HEVC). Quando a cópia fica pronta, troca para ela com crossfade, e das próximas vezes abre direto a cópia. Vídeos que já cabem tocam o original. As cópias ficam em `~/Library/Caches/app.ondo.Ondo/optimized` e são apagadas depois de 30 dias sem uso.
- **GIFs grandes** (opção, desligada): quando os quadros decodificados passariam de 64 MB, o Ondo toca o GIF na hora e, em segundo plano, converte uma vez em vídeo HEVC (H.264 em Mac sem encoder HEVC). Quando termina, troca para o vídeo com crossfade. A memória cai de centenas para algumas dezenas de MB, mas o vídeo custa CPU contínua: num MacBook Pro, uns 7% somando o `VTDecoderXPCService`, contra ~0,1% do GIF. Os vídeos ficam em `~/Library/Caches/app.ondo.Ondo/transcoded` e são apagados depois de 30 dias sem uso. A transparência vira fundo preto, como já acontecia no GIF.
- **Telas não-Retina:** os GIFs são redimensionados com Lanczos para o tamanho exato da tela, o que deixa a imagem mais nítida. Isso custa memória extra (até 256 MB por monitor).
- **Tela de bloqueio** (Preferências › Exibição, desligada por padrão): põe um quadro parado do arquivo como fundo do sistema. Ele aparece na tela de bloqueio, no Mission Control e no login: o fundo antigo não aparece antes do Ondo abrir, porque o Ondo começa tocando desse mesmo quadro. Ao desligar, ou em **Remover wallpaper**, o fundo original volta. Limites do macOS:
  - a barra de menus escolhe o modo claro ou escuro pelo topo do fundo do sistema e só recalcula no Mission Control. Ao trocar de um arquivo claro para um escuro, a barra pode ficar clara até você abrir o Mission Control. O quadro é gravado sem alteração, para a tela de bloqueio mostrar o arquivo como ele é;
  - só muda o Space atual de cada monitor;
  - fundos aéreos e dinâmicos podem voltar como imagem estática.

## Testar

```bash
scripts/smoke.sh
```

Gera a mídia de teste em `testmedia/` (precisa de `ffmpeg`; `gif2webp` é opcional) e builda o app. Depois roda uma cópia isolada, que não mexe nas suas preferências nem no seu fundo, e confere:

- janelas no nível do desktop;
- formatos;
- memória, leaks e CPU;
- alerta de arquivo inválido;
- instância única.

Com `--login`, também testa "Abrir no login" (o macOS mostra um aviso de item de login adicionado).

Traduções: `Resources/en.lproj/Localizable.strings` (a chave é o texto em português do código). `python3 scripts/strings.py --check` confere que nada ficou sem tradução, e `scripts/screenshots.sh` fotografa as Preferências nos dois idiomas.

Para regerar o ícone:

```bash
swift scripts/make-icon.swift
```

## Remover

1. No menu, clique em **Remover wallpaper**, para devolver o fundo original. Depois desmarque **Abrir no login** (Preferências › Geral) e clique em **Sair**.
2. Apague o app, as preferências e os quadros gerados:

```bash
rm -rf /Applications/Ondo.app ~/Library/Application\ Support/Ondo ~/Library/Caches/app.ondo.Ondo
defaults delete app.ondo.Ondo
```
