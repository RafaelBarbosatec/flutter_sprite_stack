# GPU • Desempenho, iluminação e sombras em Sprite Stack

Proposta para o renderer GPU 0.21.0, a partir da revisão `25c5c67`. O [Vale Dourado](../../awesome/vale_dourado/README.md) será a cena de referência. As metas abaixo orientam experimentos. Os únicos resultados medidos estão identificados como históricos ou como testes de compatibilidade.

**Decisão proposta.** Preservar a renderização atual por padrão. Começar com uma luz de sol opcional, normais geradas a partir dos cortes e uma sombra projetada no chão. Manter o formato dos PNGs atuais e a silhueta em degraus. A luz deve permanecer fixa no mundo ao girar a câmera. Mudar só a luz deve exigir apenas atualizar parâmetros pequenos, sem regenerar o atlas nem reescrever os cortes dos objetos.

## Ordem de execução

| Etapa | Entrega independente | Critério para avançar |
| --- | --- | --- |
| P0 | Medições reproduzíveis e avaliação isolada do Flutter Scene | Compatibilidade, custo e regressões por plataforma conhecidos |
| P1 | Descarte antecipado de regiões e redução das transferências durante o zoom | Redução do p95 no caso alvo sem perda de pixels, estabilidade ou ganho artificial por reduzir qualidade |
| L1 | Gerador de normais e visualizador de diagnóstico | Cubo, telhado, árvore e Nina passam nos testes de orientação e animação |
| L2 | Luz ambiente e sol no caminho de cena | Órbita de 360°, comparação com luz desligada e custo dentro do orçamento |
| S1 | Sombras direcionais no terreno plano | Pés ancorados, silhueta coerente, sobreposição estável e sombras entrando pelas bordas |
| L3 | Emissão e luzes locais limitadas | Janelas e postes à noite sem custo proporcional a todos os postes da vila |
| S2 | Estudo de sombras entre objetos | Só promover se o ganho visual justificar tempo de GPU e memória no celular |

L1 pode avançar junto de P1, pois o gerador trabalha fora do jogo. Fazer cada mudança de dependência, desempenho e aparência em PR separado para identificar regressões. O primeiro marco visual é um controle de horário na praça da estação, com um botão para comparar o desenho original.

## P0 • O que medir e o que atualizar

Os [testes históricos de ciclo de vida](../../packages/flutter_sprite_stack_gpu/validation/renderer-lifecycle.md) em Linux medem a chamada síncrona a `renderScene`, incluindo submissão. Em 5.000 objetos, p95 foi de 9,41 ms com a câmera parada e 43,63 ms durante o zoom. No segundo cenário, 46 de 120 amostras ultrapassaram 16,67 ms. Em 1.000 objetos, p95 de rotação foi de 13,79 ms. Esses valores não representam tempo exclusivo da GPU, FPS exibido ou desempenho do Android.

- [ ] Registrar versão do Flutter, revisão, aparelho, backend, resolução interna, efeitos e temperatura. Repetir a matriz Stress com 10 quadros de aquecimento e 120 medidos, três rodadas alternadas por variante. Separar aproximação, afastamento e trocas de LOD.
- [ ] Instrumentar candidatos, projeção, descarte, ordenação, geração de instâncias, submissão e composição. Cruzar `lastSceneStats` e `lastUploadBytes` com p50/p95/p99, quadros acima do orçamento, GC, RSS, memória estimada de texturas e tempo até o primeiro quadro. Usar traces do dispositivo para atribuir custo à GPU. Medir separadamente bytes entregues pela rede e bytes enviados à GPU.
- [ ] Repetir câmera parada, órbita, zoom contínuo, caminhada sob copas, passagem pela ponte, dois objetos sobrepostos e redimensionamento. Testar Android físico em profile, Linux e Chrome WebGL2. Incluir pelo menos um teste longo com pausa e retomada. Validar instalação web a partir da árvore que o Git efetivamente publicará.
- [ ] Metas iniciais de produto para 60 Hz. Na cena representativa, buscar p95 de quadro exibido até 16,67 ms. Com iluminação desligada, exigir igualdade de pixels e investigar qualquer regressão repetível acima de 5% em tempo ou memória. Para a luz solar, reservar até 1,5 ms adicionais por quadro e para a sombra até 1 ms, sempre dentro da folga medida. Se a base já exceder o orçamento, manter os efeitos opcionais e corrigir a base primeiro.

### Flutter Scene

A versão atual fixa `flutter_scene 0.25.1` e `scene_core 0.25.0`. O candidato `flutter_scene 0.25.4` exige `scene_core 0.25.4` e `scene_3d 0.25.4`. O [adaptador](../../packages/flutter_sprite_stack_gpu/lib/src/gpu/gpu.dart) importa APIs internas de comandos e buffers. Atualizar o par junto e preservar as versões exatas enquanto esse acoplamento existir.

| Mudança publicada | Uso proposto |
| --- | --- |
| [Scene Core 0.25.2](https://pub.dev/packages/scene_core/changelog#0252) | Consultar `textureLimits` antes de empacotar cor, normais e sombras. Tratar limites indisponíveis. Repetir testes de perda de contexto WebGL e filtragem nearest. |
| [Flutter Scene 0.25.3](https://pub.dev/packages/flutter_scene/changelog#0253) | Medir tamanho e inicialização após mudanças de leitura dos bundles. Testar `flutter_scene.web_backend=auto` só em build experimental, registrando `gpuBackendName`. Validar separadamente WebGPU e fallback WebGL2. |
| [Flutter Scene 0.25.4](https://pub.dev/packages/flutter_scene/changelog#0254) | Verificar a mudança de caminhos de `scene3d` para `scene_3d`, o manifesto e o carregamento de shaders após um build limpo. |

**Teste de compatibilidade realizado em cópia temporária.** Flutter 3.50.3 stable no Linux, core local 0.23.0, pacote GPU 0.21.0, par candidato 0.25.4. A análise estática passou e os 136 testes do pacote passaram. Compilei [web_renderer_smoke.dart](../../packages/flutter_sprite_stack_gpu/example/lib/web_renderer_smoke.dart) em release, com CanvasKit local, e rodei o [verificador](../../packages/flutter_sprite_stack_gpu/example/tool/check_web_smoke.py) em Chrome headless com WebGL2 via SwiftShader. Resultado `GPU_SMOKE_OK`. Faltam o core publicado, Linux nativo em GPU, Android físico, WebGPU e benchmarks comparativos. O teste não alterou o pubspec do projeto.

**Empacotamento observado.** O exemplo de teste continha 37 arquivos de shader do Flutter Scene somando 9.397.688 bytes. O servidor registrou requisições de shader apenas para o bundle do Sprite Stack (18.528 bytes). Terreno e paralaxe juntos responderam por 1.657.576 bytes no disco. O caminho do nosso shader coincidiu com o do build anterior da vila, apesar do tamanho diferente. Verificar revalidação HTTP, manifesto e atualização em um navegador que já abriu a versão anterior. Evitar excluir bundles manualmente com base em um teste parcial.

Medir um build do exemplo com e sem as famílias opcionais de terreno e paralaxe no hook da aplicação consumidora. Comparar ZIP, bytes efetivamente solicitados, cache frio e tempo de build. Não desativar recursos de outros jogos globalmente no package.

As otimizações de materiais, luzes e pré-carregamento de `Scene` atendem ao renderer 3D do Flutter Scene. Nosso código cria os próprios passes e usa `SpriteStackScene`. Medir as mudanças que chegam ao backend compartilhado antes de atribuir qualquer ganho aos nossos sprites. Preservar o [empacotamento web](../../awesome/vale_dourado/tool/build_web.py) que exclui as regras Git geradas e verifica os bundles.

## P1 • Otimizar câmera e lotes

1. **Regiões estáticas.** Hoje [GpuSceneBatch](../../packages/flutter_sprite_stack_gpu/lib/src/gpu_scene_batch.dart) chama `projectObject` antes de verificar a visibilidade individual. Testar blocos com limites conservadores em coordenadas do mundo para rejeitar conjuntos inteiros. Incluir altura, balanço, grupos, contorno e alcance de sombra. Manter caminho dinâmico para objetos mutáveis, preservar índices originais nos empates e invalidar blocos ao editar. Comparar a lista de visíveis com a varredura completa. Em vista aberta, a maioria pode estar visível e o índice pode custar mais do que poupa.
2. **Câmera móvel.** A [geometria retida](../../packages/flutter_sprite_stack_gpu/validation/persistent.md) ainda depende da projeção. O caminho instanciado já existe. Prototipar um registro imutável de limites e UVs por corte mais transformação por objeto e câmera por quadro. Começar em objetos rígidos sem roll. Comparar bytes, atributos disponíveis, chamadas e tempo com o layout atual de 48 floats por instância. Garantir profundidade por plano, recorte Bayer, pixel snap e paridade com o caminho expandido. Se o backend não oferecer indexação eficiente, medir uma variante compacta por corte antes de aumentar a quantidade de draws.
3. **Contornos e preenchimento.** A mesma geometria de contorno ainda passa em quatro direções. Medir com e sem contorno em cenas que o utilizam. O Vale Dourado atual desativa contornos nos objetos, então usar também Stress. Investigar descarte de fragmentos transparentes e área sobreposta antes de substituir o contorno. Evitar bordas internas entre cortes.
4. **LOD e transferências.** Medir picos ao cruzar limiares e testar histerese opcional antes de reduzir resolução. Manter [uploads parciais](../../packages/flutter_sprite_stack_gpu/validation/partial-uploads.md) experimentais. Na medição de um objeto móvel a transferência mediana caiu de 2.881.820 para 7.580 bytes, mas p95 caiu só de 11,133 para 10,572 ms. A câmera móvel invalida as projeções. Nunca promover esse caminho apenas pela economia de bytes.

Meta de triagem de P1 sugerida para Stress com 5.000 objetos e zoom contínuo, com a mesma resolução, cena e efeitos, é reduzir o p95 em pelo menos 15% frente à base refeita na mesma máquina. Exigir menos quadros acima do orçamento e verificar o p99. Medir cada otimização isolada antes de combinar.

## L1 • Das camadas às normais

O [SpriteFusion Sprite Normals](https://github.com/Hugo-Dz/spritefusion-sprite-normals) separa [quadros e componentes do sprite](https://github.com/Hugo-Dz/spritefusion-sprite-normals/blob/main/src/lib.rs), estima [relevo da silhueta e da luminosidade](https://github.com/Hugo-Dz/spritefusion-sprite-normals/blob/main/src/relief.rs) e transforma a inclinação em normal. É uma boa referência para sprites planos e detalhes pintados. Aplicar a técnica a cada corte horizontal isolado arredondaria repetidamente cada andar de uma parede e perderia a inclinação do telhado entre camadas.

- [ ] Criar ferramenta offline em Dart para reconstruir a ocupação por quadro com [SpriteStack.toVolume](../../lib/src/sprite_stack.dart) e [SpriteStackVolume](../../lib/src/sprite_stack_volume.dart). Usar a máscara de alfa original e amostras vazias fora do volume. Nunca misturar quadros adjacentes.
- [ ] Comparar normais de faces expostas com o gradiente negativo de uma ocupação suavizada nos três eixos. Dividir a derivada vertical pelo espaçamento entre cortes. Converter o eixo das linhas do PNG para o sistema do mundo uma vez. Tratar gradiente zero, folhas finas, interiores revelados por LOD e `SliceCut`. Uma única normal por texel aproxima quinas com várias faces visíveis. Verificar essa limitação de perto antes de ampliar a técnica.
- [ ] Exportar atlas auxiliar opcional com os mesmos retângulos, padding, UVs e frames do atlas de cor. Começar com RGBA8 linear, RGB para a normal local codificada e A para emissão opcional. Gravar bytes crus, sem sRGB ou pré-multiplicação, com amostragem nearest. A cobertura continua no atlas de cor. Validar dimensões e versão da arte ao carregar.
- [ ] Um atlas RGBA8 adicional de 2048² custa 16 MiB na GPU e um de 4096² custa 64 MiB, antes de cópias no host. Liberar temporários, compartilhar por modelo e medir pico. Avaliar codificação octaédrica em dois canais somente com suporte e economia comprovados. Evitar guardar apenas XY e reconstruir Z sempre positivo, pois há superfícies voltadas para baixo.
- [ ] Visualizar RGB e iluminação em cubo, rampa, telhado, árvore e nove poses da Nina. Validar com luz vertical, luz lateral e rotação do objeto independente da câmera. Tratar detalhes pintados como parâmetro artístico opcional, especialmente nos modelos que já contêm sombra na paleta.

### Verificação inicial com a arte do Vale Dourado

Reproduzi a distribuição em prateleiras de [SpriteStackAtlas.pack](../../lib/src/sprite_stack_atlas.dart) com os 25 modelos do [manifesto](../../awesome/vale_dourado/assets/village.json) mais a Nina (36 cortes de 29 × 29 em nove poses). São 1.208 retângulos únicos de corte e pose. Com margem de um pixel e largura máxima de 4096, o empacotamento calculado ocupa 4093 × 799. Uma segunda textura RGBA8 com esse layout acrescentaria **12,48 MiB** de pixels na GPU. Limitar a largura a 2048 produz 2041 × 1601 e **12,47 MiB**. A largura menor ajuda a caber em dispositivos com limite inferior, mas quase não reduz a área. São estimativas sem mipmaps, alinhamento do driver ou cópias no host.

Também contei voxels sólidos com pelo menos um vizinho vazio entre os seis vizinhos axiais. Com alfa ≥ 128 e bordas vazias, a diferença central de ocupação nos três eixos deu vetor nulo em 14 de 368 voxels expostos do poste e 72 de 7.664 na ponte. Na estação e na Nina, zero casos. **Incluir o poste e a ponte como testes obrigatórios.** Antes de normalizar, detectar módulo quase zero, tentar um campo suavizado e, se persistir, usar uma normal estável escolhida entre faces expostas. Conferir o resultado em movimento. Diferentes faces do mesmo texel podem exigir uma regra de seleção por direção de vista.

## L2 • Primeira luz dinâmica

**Escopo.** Estender `renderScene` com uma configuração opcional. Prototipar `lighting` com ambiente, cor, intensidade e direção do sol em coordenadas de mundo. A direção aponta da superfície para a fonte. No modo inicial, objetos sem mapa continuam com a cor original. Manter `render()` plano e o caminho sem iluminação intactos.

- [ ] Criar uma variante de [slice.frag](../../packages/flutter_sprite_stack_gpu/shaders/slice.frag) para os corpos iluminados. Amostrar cor e normal com o mesmo `art_uv()`, mantendo descarte por alfa, recorte pixelado, transparência, profundidade e contorno. Evitar ler a textura auxiliar quando a iluminação estiver desligada.
- [ ] Passar a orientação local para os dois caminhos de vértice, [instanciado](../../packages/flutter_sprite_stack_gpu/shaders/instance.vert) e [expandido](../../packages/flutter_sprite_stack_gpu/shaders/slice.vert). Usar a transformação inversa transposta para escala não uniforme, inclusive espaçamento vertical, sem aplicar a correção duas vezes. Considerar yaw do filho e do grupo. O ângulo projetado mistura câmera e objeto. Usá-lo diretamente faria a luz girar com a câmera. Documentar inicialmente roll, deformação e billboards sem suporte e usar a variante original nesses casos.
- [ ] Começar com luz difusa em espaço linear. Multiplicar a cor de base por ambiente mais luz direta ponderada por `max(dot(N, L), 0)`. Comparar transição contínua com três ou quatro tons para preservar pixel art. Verificar a conversão de cor e a convenção de alfa em cada backend. Evitar aplicar sombra duas vezes nas áreas já escuras da arte.
- [ ] Agrupar os parâmetros do sol em um uniforme por quadro. Medir o custo da segunda textura, da orientação por objeto e de novos bindings. Evitar um draw por objeto. Verificar que o layout sem iluminação, os pixels e o custo de inicialização permanecem iguais.
- [ ] Mostrar na estação o mesmo pôr do sol em quatro ângulos e o sol se movendo com a câmera parada. A fachada iluminada deve continuar a mesma durante a órbita. A sombra deve mudar de lado quando o sol cruza o céu.

## S1 • Sombras projetadas no solo

O [atlas de pegadas](../../packages/flutter_sprite_stack_gpu/lib/src/footprint_atlas.dart) reúne o alfa de todos os cortes por quadro. É rápido e perde a altura de cada ponto. Uma normal descreve a orientação local. Para calcular uma sombra, também precisamos saber se há algo bloqueando a luz entre a superfície e a fonte.

| Modo proposto | Conteúdo | Custo a verificar |
| --- | --- | --- |
| Atual, padrão | Pegada deslocada, com suporte a grupos | Referência visual e de desempenho |
| Direcional, sol fixo | Uma máscara projetada por modelo, pose e direção relativa efetivamente usada | Memória de atlas, composição de grupos, reaproveitamento |
| Direcional, sol móvel | Reprojetar em alvo de cobertura com resolução limitada, reutilizável enquanto luz e objetos permanecerem iguais no mundo | Passes, área preenchida, trocas de alvo e estabilidade temporal |

1. **Validar a geometria.** Para um ponto do corte em coordenadas do mundo, projetar `p.xy - (p.z - chãoZ) * L.xy / L.z` quando o sol estiver acima do horizonte. Incluir escala, altura do objeto, rotação e espaçamento. Limitar comprimento, atenuar a intensidade ao entardecer e desligar a componente direta quando o sol se põe. Testar poste com sol a pino, a 45° e rasante.
2. **Começar com sol fixo.** Projetar os cortes de uma casa e uma árvore e unir a cobertura antes da composição. Não escurecer a cada fatia. Preservar sombra de contato curta para Nina enquanto ela anda. Orçar chaves de cache por modelo, pose, direção no espaço local e inclinação. Nunca criar uma textura por instância a cada quadro. Só quantizar direções se a transição não produzir saltos visíveis.
3. **Integrar o piso.** No Vale Dourado a classe [Terrain](../../awesome/vale_dourado/lib/village.dart) desenha o mapa em Canvas atrás do frame transparente. Uma máscara translúcida no frame já pode escurecer esse chão. Para distinguir água, tablado e grama, fornecer uma máscara de receptores alinhada ao mapa ou mover o piso para o passe de solo GPU. Se o terreno já tem sombra pintada, criar uma variante neutra para o teste. O primeiro protótipo só recebe sombra no plano do chão.
4. **Preservar estabilidade.** Usar os limites da sombra para incluir objetos fora da tela que projetem para dentro. Em sol móvel, testar uma máscara comum com cobertura binária, composta uma vez por luz. Sobreposição não deve somar opacidade descontroladamente. Manter teste de profundidade nas sombras de cena sem escrita, conforme a [correção da 0.21.0](../../packages/flutter_sprite_stack_gpu/CHANGELOG.md). Verificar interseções durante zoom e rotação, incluindo recortes de câmera. O recorte que revela Nina não deve abrir um buraco físico na sombra da árvore.
5. **Comparar arte e custo.** Começar com borda dura alinhada à grade. Avaliar dithering Bayer opcional e blur somente se o ganho justificar as leituras extras. Em WebGL2 e no Android, validar suporte ao formato de cobertura, limpeza e descarte dos alvos ao redimensionar ou perder contexto.

## L3 e S2 • Luzes da vila e evolução

- [ ] **Janelas e lanternas.** Aplicar uma máscara de emissão para conservar o brilho da janela ao anoitecer. Para iluminar Nina e a parede vizinha, testar até quatro luzes locais visíveis com raio e atenuação. Reconstruir ou passar a posição do fragmento em espaço de mundo. Medir custo antes de usar listas por região. Evitar troca brusca na seleção das luzes.
- [ ] **Direção de arte.** Sincronizar paleta do céu, lago e terreno com a hora do dia. Esses elementos são específicos do exemplo. O renderer recebe parâmetros de luz e materiais.
- [ ] **Sombras sobre outros objetos.** Comparar um mapa de profundidade do sol com o modo de solo. Exige segunda vista, profundidade amostrável ou codificada em cor, teste de alfa dos cortes, coordenadas no espaço da luz, compensação de precisão e controle de tremulação. A profundidade da câmera principal não contém a visão do sol. Excluir partículas e transparências do primeiro teste. Adiar sombras de postes individuais.
- [ ] **Entrega.** Publicar exemplos com controles independentes de iluminação e sombra, imagens de regressão, tabela de custos e limites por plataforma. Não mudar os padrões de jogos existentes nesta sequência.

### Demonstração de aceite

1. Abrir a vila na vista antiga e alternar a luz. Verificar que a arte sem luz permanece idêntica.
2. Manter o sol à esquerda do mapa e orbitar o relógio. Conferir janelas, fachadas, telhas e orientação das sombras.
3. Mover o sol sem mover a câmera. Registrar uploads de geometria e memória. Confirmar ausência de recriação dos modelos.
4. Caminhar com Nina da estação até a ponte, passando sob uma árvore e atrás do telhado. Conferir animação, recorte, sombra de contato e transição de LOD.
5. Repetir no navegador a partir do ZIP extraído em subpasta, no Linux e no Android físico. Comparar com a versão sem efeitos antes de promover qualquer opção.
