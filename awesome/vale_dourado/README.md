# Vale Dourado

Diorama ferroviário interativo criado com Flutter, [flutter_sprite_stack](../../) e [flutter_sprite_stack_gpu](../../packages/flutter_sprite_stack_gpu). Os dois packages são dependências locais. A imagem de referência guiou a composição e a paleta. Todos os modelos podem ser vistos de qualquer lado.

![Vista da vila ao pôr do sol](preview/valley.png)

[Ver a estação de perto](preview/station.png) · [Ver o outro lado da ilha](preview/reverse.png)

## Executar

A partir desta pasta, use Flutter com suporte a Flutter GPU nativo ou um navegador com WebGL2.

```sh
flutter pub get
flutter run -d linux --enable-flutter-gpu
# ou
flutter run -d chrome
# ou, para Android
flutter build apk --release
```

No Linux, `./jogar-linux.sh` compila em modo profile e ativa Flutter GPU. No bundle pré-compilado, extraia a pasta inteira e execute o mesmo script. O APK usa assinatura de desenvolvimento para testes.

## Publicar no GitHub Pages

Execute `python3 tool/build_web.py` na pasta do projeto. Extraia o conteúdo de
`build/vale-dourado-web.zip` na pasta `vale-dourado/` do site. O ZIP usa
caminhos relativos, inclui CanvasKit e verifica o manifesto e os shaders WebGL
antes de concluir. Prefira uma pasta de destino limpa.

O Flutter copia arquivos `.gitignore` para os diretórios
`assets/packages/*/flutter_scene_generated/` e `opengl_es/`. Eles protegem
os arquivos gerados no código-fonte, mas escondem os shaders de um site
versionado no Git. O script exclui esses arquivos do ZIP. Se uma publicação
anterior já os copiou, retire os quatro `.gitignore` gerados da cópia do site.
Mantenha os originais nas dependências.

Depois de adicionar a pasta ao Git, confira no repositório do site se os dois
comandos retornam arquivos antes do commit.

```sh
git ls-files 'vale-dourado/assets/packages/flutter_sprite_stack_gpu/flutter_scene_generated/manifest.json'
git ls-files 'vale-dourado/assets/packages/flutter_sprite_stack_gpu/flutter_scene_generated/opengl_es/*.shaderbundle'
```

## Explorar a pé

Na barra inferior, toque no ícone de caminhada ou aperte **E**. Nina, a cartógrafa, começa na praça da estação. Para chegar à ponte, saia pela esquerda entre o banco e o guarda-sol e siga a trilha de terra em direção ao rio.

![Nina na praça da estação](preview/nina.png)

| Ação | Toque ou mouse | Teclado |
| --- | --- | --- |
| Caminhar | Analógico esquerdo | WASD ou setas |
| Correr | Segurar o botão de corrida enquanto anda | Segurar Shift |
| Olhar em volta | Arrastar a cena | |
| Zoom | Pinça, roda do mouse ou + e − | |
| Centralizar atrás de Nina | Botão de mira ou toque duplo | C |
| Voltar ao diorama | Globo | E ou Esc |

A câmera acompanha a posição da Nina e mantém o ângulo escolhido. Os comandos seguem a tela. Arraste para girar a vista ou pressione C para voltar para trás da personagem. O analógico permite passos curtos e tolera pequenos desvios ao andar em linha reta. Ao alternar os modos, cada um mantém sua posição durante a sessão.

A [personagem](tool/traveler.py) tem 36 cortes por pose, uma pose parada e oito de caminhada. Cada passada acompanha a distância percorrida. A [simulação](lib/walk.dart) usa colisões simplificadas com as construções, troncos, objetos da praça, rio e margens. A ponte permite a travessia e acompanha o arco do tablado. Os modelos usam a grade de meio pixel (`GpuPixelArt.soft`). O recorte pixelado (`SpriteStackCutoutStyle.pixel`) mantém Nina visível atrás dos obstáculos. O tamanho dos pixels acompanha o zoom.

Para capturar o passeio no Linux, execute `flutter run -d linux --enable-flutter-gpu --dart-define=WALK=true -t tool/preview.dart`.

## Explorar em órbita

| Gesto ou botão | Ação |
| --- | --- |
| Arrastar na horizontal ou vertical | Girar em torno do alvo ou alterar a elevação |
| Pinça, roda do mouse ou + e − | Ajustar o zoom entre 0,48× e 4× |
| Arrastar com dois dedos ou ativar a mão e arrastar | Mover o alvo da câmera sobre o terreno |
| Play e pausa | Iniciar e parar a órbita automática |
| Toque simples na cena | Ocultar ou mostrar os controles |
| Toque duplo ou casa | Restaurar a vista da referência |

## Como funciona

- [Modelos](tool/models.py) gera os cortes horizontais dos 25 modelos. A paleta distingue a padaria, o café e a estação. Os dois vagões compartilham o mesmo modelo.
- [Composição](tool/village.py) posiciona 330 objetos, incluindo o viaduto, a queda d'água, a ponte, as pedras e a vegetação. Para mudar uma posição de forma permanente, edite o gerador. Ele também cria o arquivo [village.json](assets/village.json).
- [Cena](lib/village.dart) mantém as instâncias, o atlas e o renderer GPU. O terreno plano acompanha a câmera em projeção quase paralela. Caminhos, rio e trilhos fazem parte da textura do chão. Céu, montanhas e lago formam um fundo 2D. O trem fica parado na plataforma.
- [Câmera](lib/orbit.dart) calcula o alvo, a rotação e o zoom. A [interface](lib/main.dart) acumula os gestos e envia no máximo um quadro por tick. Quando a câmera está parada, reutiliza a imagem anterior.

## Reproduzir e verificar

Os PNGs já estão incluídos. Para recriá-los, use Python 3 com Pillow e NumPy. O verificador procura as skills do package em `~/.codex/skills`.

```sh
python3 tool/village.py
python3 tool/icon.py
python3 tool/check.py
flutter analyze
flutter test
flutter run -d linux --enable-flutter-gpu -t tool/preview.dart
```

A prévia salva três capturas em `build/` e percorre uma volta completa em 96 passos. A estimativa de cortes do verificador usa uma janela de 1152 × 768. O custo real depende da câmera, resolução e GPU.
