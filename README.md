# Ondo

Wallpaper animado para macOS 13+: GIF, PNG animado (APNG), WebP, HEIC animado, MP4, MOV e M4V. Fica na barra de menus, sem ícone no Dock. Roda em Apple Silicon e Intel.

## Compilar

Precisa das Command Line Tools ou do Xcode (Swift 5.9+).

```bash
./build.sh
```

Gera `build/Ondo.app` (universal, assinatura ad-hoc). Para instalar:

```bash
cp -R build/Ondo.app /Applications/
```

## Usar

Abra o `Ondo.app`: aparece um ícone na barra de menus. Para escolher o wallpaper:

- **Escolher arquivo…** (⌘O) aplica em todos os monitores.
- Arraste o arquivo para o ícone na barra de menus ou para o ícone do app.
- Pelo terminal: `open -a Ondo arquivo.mp4`.

No menu:

- **Topo:** o arquivo atual e o estado. Por exemplo, "▶ Tocando" ou "⏸ LG: app em foco".
- **Monitores** (com mais de uma tela): um arquivo diferente por monitor, ou "Usar o mesmo dos outros".
- **Recentes:** os últimos 8 arquivos, com miniatura. Um clique aplica (também dentro de cada monitor). Arquivos apagados somem da lista sozinhos.
- **Remover wallpaper:** desliga sem sair do app e devolve o seu fundo original.
- **Pausar / Continuar** (⌘P).
- **Ajuste:** Preencher, Ajustar, Esticar ou Centralizar. Só muda algo visível quando a proporção do arquivo é diferente da tela.
- **Sincronizar monitores:** monitores com o mesmo arquivo mostram o mesmo quadro. Ao voltar de uma pausa, o monitor entra no ponto em que o outro está.
- **Pausar automaticamente** (submenu):
  - **Com app em foco:** só nos monitores onde o app em foco tem janela, em todos, ou nunca. Janelas minimizadas no Stage Manager não contam.
  - **Com vídeo tocando** (ligado): pausa os monitores onde um app está tocando vídeo, como uma live, o YouTube ou uma chamada. Detecta pela trava que o app usa para a tela não apagar enquanto o vídeo roda.
  - **Com música tocando** (desligado): pausa todos os monitores enquanto algum app toca som sem vídeo (Spotify, Música, podcast). Apps que mantêm a saída de áudio sempre aberta, como alguns jogos e apps de chamada, também contam.
  - **Na bateria.**
- **Abrir no login**, **Sobre** e **Sair**.

Detalhes:

- **Pausa automática:** acontece com a tela bloqueada, o monitor ou o Mac em repouso, o protetor de tela, o modo Pouca Energia, ou quando janelas cobrem o monitor. Pausar e voltar desacelera e acelera suavemente, e a troca de arquivo usa crossfade.
- **Telas não-Retina:** os GIFs são redimensionados com Lanczos para o tamanho exato da tela, o que deixa a imagem mais nítida. Isso custa memória extra (até 256 MB por monitor).
- **Tela de bloqueio** (opção do menu, desligada por padrão): põe um quadro parado do arquivo como fundo do sistema. Ele aparece na tela de bloqueio, no Mission Control e no login: o fundo antigo não aparece antes do Ondo abrir, porque o Ondo começa tocando desse mesmo quadro. Ao desligar, ou em **Remover wallpaper**, o fundo original volta. Limites do macOS:
  - a barra de menus escolhe texto preto (com véu claro) ou branco (com véu escuro) pelo topo do fundo do sistema, e só recalcula no Mission Control. Por isso o quadro gravado tem o topo escurecido: a barra fica sempre no modo escuro e não sobra uma faixa clara sobre um wallpaper escuro depois de trocar de arquivo. Em arquivos claros, a barra ganha um véu escuro suave. Com a opção desligada, a barra segue o fundo original do sistema;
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

Para regerar o ícone:

```bash
swift scripts/make-icon.swift
```

## Remover

1. No menu, clique em **Remover wallpaper**, para devolver o fundo original. Depois desmarque **Abrir no login** e clique em **Sair**.
2. Apague o app, as preferências e os quadros gerados:

```bash
rm -rf /Applications/Ondo.app ~/Library/Application\ Support/Ondo
defaults delete app.ondo.Ondo
```
