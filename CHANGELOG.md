# Changelog

## [1.6.3](https://github.com/Ozix-3z/ondo/compare/v1.6.2...v1.6.3) (2026-12-26)


### Bug Fixes

* wallpaper não pisca preto ao trocar de app com dois monitores ([#21](https://github.com/Ozix-3z/ondo/issues/21)) ([9dc2472](https://github.com/Ozix-3z/ondo/commit/9dc24720a068a2609fbaf4f85fe821ab9bf55e3f))

## [1.6.2](https://github.com/Ozix-3z/ondo/compare/v1.6.1...v1.6.2) (2026-12-26)


### Bug Fixes

* wallpaper de vídeo não fica preto ao trocar de app com o vídeo pausado ([#19](https://github.com/Ozix-3z/ondo/issues/19)) ([f1aa500](https://github.com/Ozix-3z/ondo/commit/f1aa50083536985196d6d387d73e2ea194246845))

## [1.6.1](https://github.com/Ozix-3z/ondo/compare/v1.6.0...v1.6.1) (2026-12-22)


### Bug Fixes

* **ci:** teste da regra de foco em main.swift ([e90e391](https://github.com/Ozix-3z/ondo/commit/e90e3917879e43cfbfa61387d44e9e19001edffd))
* tela de bloqueio sem cair no fundo padrão e "app em foco" só com o app na frente ([f10a2be](https://github.com/Ozix-3z/ondo/commit/f10a2be4a6be4ac06e5842451591a3c62fa387e3))
* tela de bloqueio sem cair no fundo padrão e "app em foco" só com o app na frente ([0ade14c](https://github.com/Ozix-3z/ondo/commit/0ade14cf37e1962f0df603c6ba79b9693cea5e28))


### Performance Improvements

* GIF guarda quadros repetidos uma vez só ([263e117](https://github.com/Ozix-3z/ondo/commit/263e117d706519666821376410a42b6669cebbc4))
* limpeza de performance (GIF sem quadros repetidos, vídeo compartilhado entre monitores, sem conversão de GIF) ([b175a7b](https://github.com/Ozix-3z/ondo/commit/b175a7be1c493ddcb0b767a6372a53e8f9ba9492))
* mesmo vídeo em vários monitores decodificado uma vez só ([38db8dc](https://github.com/Ozix-3z/ondo/commit/38db8dcb211874c6055593ded812349494b9412c))
* polling de pausas consulta só o que está ligado; CI sem o diagnóstico antigo ([dbef7c7](https://github.com/Ozix-3z/ondo/commit/dbef7c7a16e43fc96d91ff8dbf4691fc91d04fd4))

## [1.6.0](https://github.com/Ozix-3z/ondo/compare/v1.5.0...v1.6.0) (2026-11-24)


### Features

* boas-vindas na primeira abertura ([c276c69](https://github.com/Ozix-3z/ondo/commit/c276c69c563304e2d358eba88f7ca152f606e5f6))
* boas-vindas na primeira abertura ([34c4063](https://github.com/Ozix-3z/ondo/commit/34c4063735aca4e2dce51353afeeddc58301c247))
* coleções, uma pasta de wallpapers que troca sozinha ([e3c820d](https://github.com/Ozix-3z/ondo/commit/e3c820d613741c61a795867515f6aa1a2933a3fd))
* coleções, uma pasta de wallpapers que troca sozinha ([7066cdc](https://github.com/Ozix-3z/ondo/commit/7066cdcdcefd00f5e58df78f9247602c531e7c22))
* Ondo em inglês, além do português ([2f7b641](https://github.com/Ozix-3z/ondo/commit/2f7b6418c07ecff6c6f90c255c914cd2d1429831))
* Ondo em inglês, além do português ([3a8f295](https://github.com/Ozix-3z/ondo/commit/3a8f2951094ebc6b69536af0fbd994af31cea9a0))
* pausa com o Mac quente e, como opção, com bateria baixa ([604a82f](https://github.com/Ozix-3z/ondo/commit/604a82f2ff05072145150eacaf8d76c52658bb06))
* pausa com o Mac quente e, como opção, com bateria baixa ([06b5cb2](https://github.com/Ozix-3z/ondo/commit/06b5cb23c13f8140230f4b78ee4040c8d005981c))
* Reduzir movimento, ⌥-clique para pausar, pasta arrastada vira coleção, diagnóstico e consumo ([be920d2](https://github.com/Ozix-3z/ondo/commit/be920d2abf1c0362bab2c5a24ff426bffba3de64))
* Reduzir movimento, ⌥-clique para pausar, pasta arrastada vira coleção, diagnóstico e consumo ([f85942a](https://github.com/Ozix-3z/ondo/commit/f85942afcd25d995a0474e2d830b67bfdcb26682))


### Bug Fixes

* marcadores i18n-ignore no fim da linha, fora do código ([cd0f6de](https://github.com/Ozix-3z/ondo/commit/cd0f6ded9dfdde7cbde630752811a29a9bc723d0))
* ondoLog chamava a si mesmo e travava o app ao abrir ([7e4a42c](https://github.com/Ozix-3z/ondo/commit/7e4a42c53c4a48de76ef75e7cd8fbcad2257e2f7))

## [1.5.0](https://github.com/Ozix-3z/ondo/compare/v1.4.0...v1.5.0) (2026-11-24)


### Features

* opção de 15 fps e loop de vídeo sem o vazamento do AVPlayerLooper ([cd2139d](https://github.com/Ozix-3z/ondo/commit/cd2139d70539e1ac5e7601a0169acbfcc7ae313b))
* opção de 15 fps para vídeos e fim do vazamento do player ([02fe00d](https://github.com/Ozix-3z/ondo/commit/02fe00d2d4671b3b23cc22ef2e933db2895b9cdb))


### Bug Fixes

* loop de vídeo sem AVPlayerLooper, que vazava memória a cada player ([4614a73](https://github.com/Ozix-3z/ondo/commit/4614a733a26f6518f7c1611a5636330ca8901444))

## [1.4.0](https://github.com/Ozix-3z/ondo/compare/v1.3.0...v1.4.0) (2026-11-24)


### Features

* vídeos mais leves, no tamanho da tela e com fps escolhido ([aec8c74](https://github.com/Ozix-3z/ondo/commit/aec8c746dd6271e11742776e070ef0da17e1dae8))
* vídeos mais leves, no tamanho da tela e com fps escolhido ([df49677](https://github.com/Ozix-3z/ondo/commit/df4967755ffd959b857f6f9e2334d1331d9805fa))

## [1.3.0](https://github.com/Ozix-3z/ondo/compare/v1.2.0...v1.3.0) (2026-11-24)


### Features

* Preferências redesenhadas e CI com fotos do painel ([c40491e](https://github.com/Ozix-3z/ondo/commit/c40491ed49b00b887b312a7a8024967e2f30ac7d))
* Preferências redesenhadas no estilo dos Ajustes do Sistema ([dfd6961](https://github.com/Ozix-3z/ondo/commit/dfd69617b79289e3ccf4fb2256cddf38fb6cc325))


### Bug Fixes

* "Otimizar GIFs grandes" vem desligado, porque o vídeo gasta CPU ([a932ccb](https://github.com/Ozix-3z/ondo/commit/a932ccb0dc65860469e1ac1e3f9cb3f7500dccfa))

## [1.2.0](https://github.com/Ozix-3z/ondo/compare/v1.1.0...v1.2.0) (2026-11-24)


### Features

* novo ícone com o desenho do glifo da barra ([470d72e](https://github.com/Ozix-3z/ondo/commit/470d72ec5b264bdfa8acabdb78106af0d7b3e2d2))
* painel de Preferências, GIFs grandes como vídeo e menu enxuto ([cfba2b5](https://github.com/Ozix-3z/ondo/commit/cfba2b5787dc353e57322ab4bf9ca946c8023bb3))
* Preferências, GIFs grandes como vídeo e ícone novo ([6922482](https://github.com/Ozix-3z/ondo/commit/69224829e76d5849169b21f283b153190a29768d))
