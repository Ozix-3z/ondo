# LoopWall

Wallpaper animado para macOS 13+: GIF, PNG animado (APNG), WebP, HEIC animado, MP4, MOV e M4V. Fica na barra de menus, sem ícone no Dock. Roda em Apple Silicon e Intel.

## Compilar

Precisa das Command Line Tools ou do Xcode (Swift 5.9+).

```bash
./build.sh
```

Gera `build/LoopWall.app` (universal, assinatura ad-hoc). Para instalar:

```bash
cp -R build/LoopWall.app /Applications/
```

## Usar

Abra o `LoopWall.app`: aparece um ícone na barra de menus. Para escolher o wallpaper:

- **Escolher arquivo…** (⌘O) aplica em todos os monitores.
- Arraste o arquivo para o ícone na barra de menus ou para o ícone do app.
- Pelo terminal: `open -a LoopWall arquivo.mp4`.

No menu:

- **Topo:** o arquivo atual e o estado. Por exemplo, "▶ Tocando" ou "⏸ LG: app em foco".
- **Monitores** (com mais de uma tela): um arquivo diferente por monitor, ou "Usar o mesmo dos outros".
- **Mostrar no Finder** e **Remover wallpaper**: desliga sem sair do app e devolve o seu fundo original.
- **Pausar / Continuar** (⌘P).
- **Ajuste:** Preencher, Ajustar, Esticar ou Centralizar. Só muda algo visível quando a proporção do arquivo é diferente da tela.
- **Sincronizar monitores:** monitores com o mesmo arquivo mostram o mesmo quadro. Ao voltar de uma pausa, o monitor entra no ponto em que o outro está.
- **Pausar com app em foco:** só no monitor do app, em todos, ou nunca.
- **Pausar na bateria**, **Abrir no login**, **Sobre** e **Sair**.

Detalhes:

- **Pausa automática:** acontece com a tela bloqueada, o monitor ou o Mac em repouso, o protetor de tela, o modo Pouca Energia, ou quando janelas cobrem o monitor. Pausar e voltar desacelera e acelera suavemente, e a troca de arquivo usa crossfade.
- **Telas não-Retina:** os GIFs são redimensionados com Lanczos para o tamanho exato da tela, o que deixa a imagem mais nítida. Isso custa memória extra (até 256 MB por monitor).
- **Fundo do sistema:** o LoopWall põe um quadro parado do arquivo como fundo do sistema, para combinar na tela de bloqueio, no Mission Control e com o app fechado. Em **Remover wallpaper**, o fundo original volta. Limites do macOS:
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
rm -rf /Applications/LoopWall.app ~/Library/Application\ Support/LoopWall
defaults delete app.loopwall.LoopWall
```
