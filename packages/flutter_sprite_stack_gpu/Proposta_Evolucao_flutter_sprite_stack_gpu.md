# Proposta de evolução do `flutter_sprite_stack_gpu`

## Documento de análise, oportunidades e recomendações para planejamento e implementação

**Objetivo:** fornecer uma visão organizada das melhorias funcionais,
arquiteturais, de produtividade e performance que podem ser avaliadas
por um agente de desenvolvimento.

**Importante:** este documento é uma proposta técnica inicial. As
funcionalidades descritas não devem ser consideradas como existentes ou
garantidas no pacote. Antes de implementar, o agente deve inspecionar o
código-fonte e a versão atual do pacote, confirmar as APIs disponíveis
do Flutter GPU/Impeller e validar cada hipótese com benchmarks.

------------------------------------------------------------------------

# 1. Visão geral e direcionamento

O `flutter_sprite_stack_gpu` tem potencial para se tornar um
renderizador 2.5D de alto desempenho para jogos desenvolvidos com
Flutter.

A recomendação é evoluir o pacote sem transformá-lo em uma engine
completa. O foco deve ser:

-   Renderização eficiente de cenas 2.5D e SpriteStacks.
-   API simples para criação e gerenciamento de objetos de jogo.
-   Recursos reutilizáveis para animação, colisão, partículas e
    cenários.
-   Ferramentas que reduzam o tempo de desenvolvimento.
-   Arquitetura independente do backend de renderização.
-   Integração opcional com Flutter, Flame, Bonfire e outros sistemas.

A estratégia deve preservar o core existente e adicionar funcionalidades
em módulos, evitando acoplamento desnecessário entre lógica de jogo,
assets e implementação GPU.

## Princípios de projeto

1.  **Compatibilidade:** preservar APIs existentes sempre que possível.
2.  **Modularidade:** recursos avançados devem ser opcionais.
3.  **Performance mensurável:** nenhuma otimização deve ser considerada
    bem-sucedida sem benchmark.
4.  **Separação de responsabilidades:** lógica de jogo não deve depender
    diretamente do backend GPU.
5.  **Fallback:** manter uma alternativa de renderização quando o
    backend GPU não estiver disponível ou não for adequado.
6.  **Escopo controlado:** priorizar recursos que agreguem valor ao
    renderizador, sem tentar recriar uma engine inteira.
7.  **Documentação:** toda funcionalidade pública deve ter exemplos,
    limitações e testes.

------------------------------------------------------------------------

# 2. Contexto técnico a confirmar

A análise inicial identificou uma arquitetura baseada em renderização de
slices como quads texturizados, agrupamento de geometria, texture atlas
e uso de Flutter GPU/Impeller.

Entre os recursos descritos na documentação estão:

-   Renderização GPU.
-   Texture atlas.
-   Profundidade e oclusão.
-   Slice LOD.
-   Frustum culling.
-   Animação por frames.
-   Grupos e sockets.
-   Sombras por footprint.
-   Outline para pixel art.
-   Follow camera no core.
-   Cutout/SliceCut.
-   Estatísticas de renderização.

A versão analisada era uma preview pública e possuía requisitos e
limitações específicos, como dependência de uma versão recente do
Flutter, Impeller e ausência de suporte Web. **Esses dados precisam ser
conferidos novamente na versão que será efetivamente desenvolvida.**

Também devem ser verificadas no código as limitações mencionadas para
cenas GPU, incluindo suporte a grupos e textura de perspectiva do
terreno.

## Auditoria inicial obrigatória

Antes de alterar o código, o agente deve:

-   Identificar a versão atual do pacote e do Flutter SDK suportado.
-   Ler README, documentação, changelog e exemplos.
-   Mapear a arquitetura do core e do renderer GPU.
-   Identificar pontos de alocação e descarte de recursos.
-   Entender o ciclo de vida de buffers, texturas e imagens.
-   Verificar quais recursos já existem, estão incompletos ou são apenas
    planejados.
-   Mapear limitações reais da API Flutter GPU utilizada.
-   Criar ou executar os testes e benchmarks existentes.
-   Registrar a linha de base de performance antes das alterações.

Não implementar novamente recursos que já existam. Primeiro avaliar se
precisam de correção, melhoria ou apenas documentação.

------------------------------------------------------------------------

# 3. Melhorias funcionais para desenvolvimento de jogos

## 3.1. Sistema de entidades e componentes

**Prioridade sugerida: alta**

Criar uma camada opcional de entidades e componentes para simplificar a
montagem de personagens, NPCs, inimigos e objetos interativos.

Exemplo conceitual:

``` dart
final player = SpriteStackEntity(
  position: Vector3(100, 0, 0),
  components: [
    SpriteStackRenderer(character),
    SpriteStackAnimationController(),
    SpriteStackMovement(),
    SpriteStackCollider.box(
      width: 32,
      height: 48,
    ),
  ],
);
```

Componentes possíveis:

-   `SpriteStackRenderer`: renderização do SpriteStack.
-   `SpriteStackAnimationController`: controle de animações.
-   `SpriteStackCollider`: colisões.
-   `SpriteStackMovement`: movimentação.
-   `SpriteStackTransform`: posição, rotação e escala.
-   `SpriteStackController`: controle ou comportamento do objeto.

Requisitos:

-   Componentes independentes e reutilizáveis.
-   Ciclo de vida bem definido.
-   Atualização por `deltaTime`.
-   Possibilidade de adicionar e remover componentes.
-   Integração opcional com a cena atual.
-   Não obrigar todos os usuários a adotar o sistema de entidades.

## 3.2. Sistema avançado de animação

**Prioridade sugerida: alta**

Evoluir o sistema de clips e animações por frames para oferecer
ferramentas de controle de animação de personagens.

### Animation State Machine

Permitir estados como:

-   Idle.
-   Walking.
-   Running.
-   Jumping.
-   Attacking.
-   Taking damage.
-   Death.

As transições devem poder ser configuradas por condições e parâmetros.

### Animation Blending

Misturar animações para reduzir transições bruscas. Exemplo: iniciar uma
animação de corrida enquanto o personagem termina uma animação de
virada.

### Animation Events

Permitir disparar eventos em frames específicos:

``` dart
animation.onEvent('footstep', () {
  audio.play('footstep');
});

animation.onEvent('attack_hit', () {
  attackController.applyHit();
});
```

Outros recursos desejáveis:

-   Playback reverso.
-   Velocidade variável.
-   Loop configurável.
-   Eventos por frame.
-   Animações sincronizadas entre componentes.
-   Blend entre animações.
-   Animação procedural de partes do personagem.
-   Controle independente de partes do personagem quando a estrutura de
    grupos e sockets permitir.

Avaliar a compatibilidade com o modelo atual de SpriteStack antes de
definir a API final.

## 3.3. Sistema de colisões e consultas espaciais

**Prioridade sugerida: alta**

Criar uma API de colisão consistente, preferencialmente independente do
renderer.

Formas e consultas sugeridas:

-   AABB.
-   Circle Collider.
-   Box Collider.
-   Capsule Collider.
-   Detecção de sobreposição.
-   Raycast.
-   Collision Layers.
-   Collision Masks.
-   Visualização de debug.

Exemplo conceitual:

``` dart
final collider = SpriteStackCollider.box(
  width: 32,
  height: 48,
  layer: CollisionLayer.player,
  mask: CollisionLayer.environment,
);
```

### Estrutura de performance

Para a primeira implementação, avaliar uma solução CPU com **Spatial
Hash Grid**.

O objetivo é evitar comparar todos os objetos entre si. O sistema deve
consultar apenas objetos que ocupam células próximas.

Não é necessário executar colisões na GPU para a maioria dos jogos 2.5D.
A solução deve priorizar simplicidade, previsibilidade e baixo custo.

## 3.4. Sistema de partículas

**Prioridade sugerida: média/alta**

Criar um `SpriteStackParticleSystem` para efeitos visuais.

Recursos:

-   Emissão contínua.
-   Explosões de partículas.
-   Velocidade e aceleração.
-   Gravidade.
-   Tempo de vida.
-   Rotação.
-   Escala progressiva.
-   Fade in/out.
-   Emissão por eventos.
-   Emissão em regiões de objetos.

Exemplo conceitual:

``` dart
final particles = SpriteStackParticleSystem(
  maxParticles: 500,
  emissionRate: 30,
  lifetime: 1.5,
  gravity: const Vector3(0, 0, -9.8),
);
```

Requisitos de performance:

-   Não criar um draw call por partícula.
-   Agrupar partículas em batches.
-   Reutilizar buffers e estruturas de dados.
-   Evitar alocações por frame.
-   Oferecer limites configuráveis.
-   Permitir pausar, limpar e reiniciar sistemas.

## 3.5. Sistema de iluminação

**Prioridade sugerida: média**

Investigar suporte a iluminação dinâmica opcional.

Recursos possíveis:

-   Point Lights.
-   Directional Light.
-   Ambient Light.
-   Cor e intensidade.
-   Raio de influência.
-   Normal Maps.
-   Sombras dinâmicas simplificadas.

Uma possibilidade é permitir normal maps associados às texturas, para
produzir iluminação que respeite o volume visual dos personagens e
objetos.

A iluminação deve ser um módulo opcional. É necessário medir seu impacto
em diferentes GPUs e oferecer configurações de qualidade.

Não implementar iluminação complexa sem antes definir o modelo de
coordenadas, a representação das normais e o custo de amostragem dos
shaders.

## 3.6. Tilemap e construção de mundos

**Prioridade sugerida: alta**

Evoluir o suporte a ground patches para um sistema de construção de
cenários.

Recursos:

-   Tilemap isométrico.
-   Grid configurável.
-   Chunk loading.
-   Layers.
-   Terrenos com diferentes alturas.
-   Objetos decorativos.
-   Obstáculos.
-   Caminhos.
-   Streaming de mapas.
-   Editor de mapas.

Exemplo conceitual:

``` dart
final world = SpriteStackWorld(
  chunkSize: 16,
  tileSize: 32,
);

world.addLayer(
  SpriteStackTileLayer(
    name: 'ground',
    tiles: groundTiles,
  ),
);

world.addLayer(
  SpriteStackTileLayer(
    name: 'decoration',
    tiles: decorations,
  ),
);
```

### Sistema de chunks

O mapa deve ser dividido em regiões. Apenas chunks relevantes para a
câmera devem ser preparados e renderizados.

Avaliar:

-   Carregamento e descarregamento por distância.
-   Cache de chunks.
-   Atualização incremental.
-   Integração com culling.
-   Separação entre terreno, decoração e objetos interativos.

------------------------------------------------------------------------

# 4. Melhorias de performance do renderer GPU

As sugestões desta seção são hipóteses de otimização. Cada uma deve ser
validada por profiling e benchmarks, considerando as limitações reais da
API Flutter GPU.

## 4.1. Reutilização de Vertex Buffers

**Prioridade sugerida: muito alta**

Investigar a reutilização de buffers persistentes em vez de reconstruir
e enviar toda a geometria a cada frame.

Arquitetura conceitual:

``` text
Scene
  |
  v
Scene Update
  |
  v
Dirty Objects
  |
  v
Vertex Buffer Manager
  |
  v
GPU Renderer
```

Fluxo proposto:

1.  A cena identifica os objetos que sofreram alterações.
2.  Apenas os dados desses objetos são atualizados.
3.  Objetos estáticos mantêm seus dados.
4.  O renderer envia somente os dados necessários.

Investigar:

-   Estratégia de alocação e capacidade dos buffers.
-   Atualização parcial versus reconstrução completa.
-   Fragmentação e crescimento de buffers.
-   Sincronização entre CPU e GPU.
-   Ciclo de vida e descarte de recursos.
-   Possibilidade real de atualização parcial na API Flutter GPU.

Não assumir que atualização parcial será sempre mais rápida. Comparar
com reconstrução de buffers em diferentes cargas de trabalho.

## 4.2. Separação entre objetos estáticos e dinâmicos

**Prioridade sugerida: muito alta**

Separar os objetos que raramente mudam daqueles que precisam ser
atualizados constantemente.

Exemplo de cenário:

-   2.000 árvores.
-   500 casas.
-   300 pedras.
-   20 personagens.
-   50 objetos animados.

Classificação sugerida:

  Static Batch   Dynamic Batch
  -------------- ------------------
  Árvores        Personagens
  Casas          NPCs
  Pedras         Inimigos
  Cenário        Partículas
  Decoração      Objetos animados

Objetos estáticos devem ser preparados e armazenados em batches
persistentes. Objetos dinâmicos devem ser atualizados conforme suas
alterações.

Avaliar uma terceira categoria para objetos cuja geometria não muda, mas
que recebem transformações simples.

## 4.3. GPU Instancing

**Prioridade sugerida: muito alta**

Investigar uma API de instancing para objetos que compartilham geometria
e textura.

Exemplo: centenas de árvores usando o mesmo asset, mas com posições,
escalas e rotações diferentes.

API conceitual:

``` dart
renderer.drawInstanced(
  stack: tree,
  instances: treeInstances,
);
```

Dados por instância:

``` dart
class SpriteStackInstance {
  final Vector3 position;
  final double scale;
  final double yaw;
  final Color color;
}
```

Benefícios esperados:

-   Redução da repetição de dados de geometria.
-   Menor volume de dados enviado à GPU.
-   Menor custo de preparação para objetos repetidos.
-   Melhor escalabilidade em cenários com muitos assets iguais.

A implementação deve considerar que instancing não elimina o custo de
renderizar todos os slices. Avaliar como agrupar instâncias com
diferentes quantidades de slices, materiais ou níveis de detalhe.

## 4.4. Culling hierárquico

**Prioridade sugerida: alta**

O pacote já possui frustum culling e Slice LOD. Evoluir o sistema com:

-   Frustum Culling por chunks.
-   Occlusion Culling.
-   Distance Culling.
-   Visibility Cache.
-   Hierarchical Culling.

### Hierarchical Culling

Em vez de verificar milhares de objetos individualmente, verificar
primeiro os limites de grupos ou chunks.

``` text
World
 ├── Chunk A
 │    ├── Tree
 │    ├── House
 │    └── Rock
 │
 ├── Chunk B
 │    ├── Tree
 │    └── House
 │
 └── Chunk C
      ├── Tree
      └── Rock
```

Se um chunk estiver completamente fora da região visível, seus objetos
podem ser descartados sem verificações individuais mais caras.

Avaliar o custo de manutenção dos limites dos grupos quando objetos se
movimentam.

## 4.5. Otimização de outlines e sombras

**Prioridade sugerida: média/alta**

A implementação documentada de outline pode desenhar cada slice em
múltiplos deslocamentos. Isso pode multiplicar a quantidade de quads.

Investigar alternativas:

1.  **Outline por shader:** detectar bordas a partir da textura e dos
    pixels vizinhos.
2.  **Outline pré-calculado:** gerar uma textura de contorno durante a
    preparação dos assets.
3.  **Outline por grupo:** gerar uma máscara única para grupos de
    objetos.

Para sombras:

-   Pré-calcular sombras estáticas.
-   Manter sombras dinâmicas para objetos móveis.
-   Reutilizar footprint masks.
-   Evitar recomputar dados quando o objeto não mudou.

Comparar qualidade visual, memória, número de amostragens e custo de
GPU.

## 4.6. Redução de alocações de imagens por frame

**Prioridade sugerida: alta**

A documentação analisada informa que chamadas de `render()` ou
`renderScene()` retornam uma nova `ui.Image`, que precisa ter seu ciclo
de vida gerenciado.

Investigar uma API para renderizar em um target reutilizável, caso a API
Flutter GPU permita:

``` dart
renderer.renderTo(
  target: reusableTarget,
  scene: scene,
);
```

Benefícios potenciais:

-   Menos alocações.
-   Menor pressão sobre memória.
-   Menos gerenciamento de recursos.
-   Menor risco de picos de GC.
-   Menor trabalho para disponibilizar o frame ao widget.

Antes de implementar, verificar como o Flutter GPU disponibiliza render
targets e como o resultado pode ser apresentado pelo Flutter. Se não
houver suporte adequado, documentar a limitação e avaliar alternativas
compatíveis.

## 4.7. Adaptive Slice LOD

**Prioridade sugerida: média/alta**

O LOD existente pode evoluir para considerar não apenas distância, mas
também o tamanho projetado do objeto na tela e o orçamento de frame.

Estratégia conceitual:

  Situação                       Estratégia
  ------------------------------ ----------------------------
  Objeto próximo                 Todas as slices
  Objeto em distância média      Redução moderada
  Objeto distante                Redução agressiva
  Objeto muito pequeno na tela   Representação simplificada

Investigar:

-   Limiares por asset.
-   LODs previamente preparados.
-   Histerese para evitar alternância constante entre níveis.
-   Transições visuais.
-   Configuração por qualidade.
-   Integração com culling e chunks.

## 4.8. Texture Atlas inteligente

**Prioridade sugerida: média/alta**

Evoluir o gerenciamento de atlas com:

-   Múltiplos atlas pages.
-   Carregamento sob demanda.
-   Remoção de assets não utilizados.
-   Compressão de texturas quando compatível.
-   Asset streaming.
-   Compartilhamento de texturas entre cenas.
-   Cache e política de descarte.
-   Controle de limites por dispositivo.

O gerenciador deve identificar quais texturas precisam estar carregadas
conforme a região do mapa e os objetos ativos.

Atenção a limites de tamanho de textura, formatos suportados, memória
disponível e compatibilidade entre plataformas.

## 4.9. Renderização em resolução adaptativa

**Prioridade sugerida: média**

Permitir renderização em resolução reduzida quando necessário:

-   Qualidade alta: resolução nativa.
-   Qualidade média: escala intermediária.
-   Qualidade baixa: escala reduzida.

O resultado seria ampliado para a resolução final.

Para pixel art, preservar nearest sampling e considerar escalas inteiras
sempre que possível, evitando perda de nitidez.

A resolução adaptativa deve ser controlada por configuração ou por um
sistema de qualidade. Não deve oscilar agressivamente a cada frame.

------------------------------------------------------------------------

# 5. Ferramentas de desenvolvimento

Além do runtime, ferramentas de autoria podem reduzir bastante o tempo
de desenvolvimento.

## 5.1. Performance Profiler

**Prioridade sugerida: alta**

Criar um painel de diagnóstico com:

-   FPS e frame time.
-   CPU time.
-   GPU time, quando mensurável.
-   Draw calls.
-   Total de quads.
-   Total de slices.
-   Memória de texturas.
-   Objetos visíveis.
-   Objetos descartados pelo culling.
-   Quantidade de batches.
-   Alocações e descarte de recursos, quando instrumentáveis.

Diferenciar claramente métricas medidas, estimadas e indisponíveis. Não
apresentar tempo de GPU como se fosse medido diretamente quando a API
fornecer apenas tempo de CPU ou submissão.

## 5.2. Scene Editor

**Prioridade sugerida: média/alta**

Criar uma ferramenta visual para:

-   Posicionar objetos.
-   Configurar profundidade.
-   Ajustar câmera.
-   Configurar iluminação.
-   Editar grupos e sockets.
-   Visualizar colisões.
-   Organizar hierarquia da cena.
-   Salvar e carregar cenários.

Avaliar um formato de cena serializável, como JSON, com versionamento e
migrações.

## 5.3. Animation Editor

**Prioridade sugerida: média**

Editor com:

-   Timeline.
-   Visualização de frames.
-   Configuração de clips.
-   Eventos.
-   Transições.
-   Pré-visualização.
-   Ajuste de velocidade e loop.

O formato exportado deve ser compatível com o runtime e documentado.

## 5.4. Asset Pipeline

**Prioridade sugerida: média/alta**

Ferramentas para automatizar preparação e validação de assets:

-   Converter imagens em SpriteStacks.
-   Gerar atlas.
-   Criar footprint masks.
-   Validar dimensões.
-   Detectar assets duplicados.
-   Gerar versões de LOD.
-   Validar metadados.
-   Gerar relatórios de uso de memória.

O pipeline deve ser repetível e adequado para integração com CI.

------------------------------------------------------------------------

# 6. Arquitetura recomendada

Uma decisão estratégica é evitar acoplar o core ao Flutter GPU.

A proposta é manter uma interface de renderização com implementações
independentes.

``` text
SpriteStack Core
  |
  |-- Scene
  |-- Camera
  |-- Objects
  |-- Animation
  |-- Transform
  |-- Collision
  |
  v
SpriteStack Renderer Interface
  |
  |-- Render
  |-- Update
  |-- Dispose
  |-- Capabilities
  |
  +-------------------+-------------------+
  |                   |                   |
  v                   v                   v
CPU Renderer      GPU Renderer       Future Backends
Canvas/Software   Flutter GPU        Other
```

Integrações opcionais:

-   Flutter Widget.
-   Flame.
-   Bonfire.
-   Outros sistemas de jogo.

## Requisitos arquiteturais

-   O core não deve depender de classes específicas do renderer GPU.
-   A lógica de jogo deve funcionar independentemente do backend.
-   A interface deve expor capacidades suportadas pelo backend.
-   Recursos indisponíveis devem ser detectáveis pelo desenvolvedor.
-   O fallback deve ser explícito e documentado.
-   O ciclo de vida dos recursos GPU deve ser centralizado.
-   A API pública deve evitar expor detalhes internos desnecessários.

Essa arquitetura preserva a possibilidade de usar o pacote em aplicações
Flutter convencionais e em diferentes estruturas de jogos.

Também permite que assets sejam independentes da engine e consumidos por
ferramentas externas.

------------------------------------------------------------------------

# 7. Plano de benchmarks e validação

Antes e depois de cada otimização, criar benchmarks reproduzíveis.

Os números abaixo são **cenários de teste sugeridos**, não resultados
medidos nem garantias de capacidade.

## Cenário A --- Objetos repetidos

-   5.000 árvores.
-   Mesmo asset.
-   Posições e escalas variadas.
-   Câmera em movimento.

Objetivo: avaliar instancing, batching e culling.

## Cenário B --- Personagens animados

-   500 personagens.
-   Animações simultâneas.
-   Diferentes estados e velocidades.

Objetivo: avaliar atualização de animações, geometria dinâmica e custo
de slices.

## Cenário C --- Cenário complexo

-   10.000 objetos estáticos e dinâmicos misturados.
-   Diferentes assets.
-   Parte dos objetos fora da câmera.

Objetivo: avaliar chunks, buffers persistentes, culling hierárquico e
atlas.

## Cenário D --- Efeitos

-   2.000 partículas.
-   Sombras.
-   Outlines.
-   Diferentes tamanhos e tempos de vida.

Objetivo: avaliar batching de partículas, shaders e custo de efeitos.

## Métricas obrigatórias

Medir separadamente:

-   Tempo de preparação da geometria na CPU.
-   Tempo de atualização da cena.
-   Tempo de submissão de comandos.
-   Tempo real de GPU, se disponível.
-   Tempo de apresentação do frame.
-   Consumo de memória.
-   Memória de texturas.
-   Quantidade de draw calls.
-   Quantidade de quads e slices.
-   Picos de alocação e GC.

## Matriz de dispositivos

Testar, no mínimo:

-   Um dispositivo Android intermediário.
-   Um dispositivo Android de entrada, se suportado.
-   Um dispositivo Android de alto desempenho.
-   Um dispositivo iOS compatível, se fizer parte do escopo.
-   Diferentes GPUs e drivers sempre que possível.

Os benchmarks devem usar builds de release ou profile apropriados, e não
apenas execução em debug.

Registrar versão do Flutter, sistema operacional, dispositivo, GPU,
resolução, configurações e condições do teste.

## Critérios de aceitação

Cada melhoria deve ter:

1.  Benchmark anterior.
2.  Benchmark posterior.
3.  Testes funcionais.
4.  Testes de regressão visual.
5.  Medição de memória.
6.  Documentação das limitações.
7.  Evidência de que não houve regressão relevante em outros cenários.

------------------------------------------------------------------------

# 8. Priorização sugerida

A tabela abaixo é uma proposta inicial. O agente deve reavaliar as
prioridades após a auditoria do código, considerando esforço,
dependências e resultados dos benchmarks.

  -----------------------------------------------------------------------
  Prioridade              Recurso                 Motivo
  ----------------------- ----------------------- -----------------------
  P0                      Benchmark GPU real      Estabelecer linha de
                                                  base

  P0                      Reutilização de buffers Reduzir trabalho e
                                                  transferência de dados

  P0                      Completar suporte a     Consistência funcional
                          grupos em renderScene   

  P0                      Investigar textura de   Completar capacidades
                          perspectiva do terreno  de cena

  P1                      Static/Dynamic batching Evitar reconstruções
                                                  desnecessárias

  P1                      GPU Instancing          Melhorar cenários com
                                                  objetos repetidos

  P1                      Hierarchical Culling    Reduzir trabalho de
                                                  preparação

  P1                      Scene Editor            Aumentar produtividade

  P1                      Animation State Machine Facilitar gameplay

  P1                      Collision System        Recurso básico para
                                                  jogos

  P2                      Particle System         Efeitos visuais

  P2                      Dynamic Lighting        Qualidade visual

  P2                      Tilemap/Chunk System    Construção de mundos

  P2                      Asset Streaming         Escalabilidade de
                                                  cenários

  P3                      Skeletal Animation      Animação avançada
  -----------------------------------------------------------------------

## Sugestão de fases

### Fase 0 --- Auditoria e baseline

-   Inspecionar o código e a documentação.
-   Identificar recursos existentes e incompletos.
-   Mapear limitações do Flutter GPU.
-   Criar benchmarks.
-   Registrar métricas de referência.
-   Definir arquitetura e critérios de aceitação.

### Fase 1 --- Estabilidade e performance do renderer

-   Investigar reutilização de buffers.
-   Separar objetos estáticos e dinâmicos.
-   Avaliar GPU Instancing.
-   Melhorar culling.
-   Investigar render targets reutilizáveis.
-   Completar funcionalidades de cena que estejam incompletas.

### Fase 2 --- Recursos essenciais de gameplay

-   Sistema de entidades e componentes.
-   Sistema de colisões.
-   Animation State Machine.
-   Eventos de animação.
-   Ferramentas de debug.

### Fase 3 --- Mundos e efeitos

-   Tilemap.
-   Chunks.
-   Asset streaming.
-   Particle System.
-   Iluminação opcional.
-   Otimização de sombras e outlines.

### Fase 4 --- Ferramentas de autoria

-   Scene Editor.
-   Animation Editor.
-   Asset Pipeline.
-   Profiler visual.

As fases não precisam ser implementadas rigidamente nessa ordem.
Dependências identificadas na auditoria podem justificar alterações.

------------------------------------------------------------------------

# 9. Riscos e pontos de atenção

## Dependência do Flutter GPU

A disponibilidade e a maturidade das APIs podem limitar algumas
otimizações. Não projetar funcionalidades com base em APIs hipotéticas.

## Custo de manutenção

Sistemas como entidades, física, iluminação e editores podem aumentar
muito o escopo. Mantê-los modulares e opcionais.

## Overengineering

Não implementar uma engine completa dentro do pacote. Priorizar recursos
diretamente relacionados à renderização e à experiência de
desenvolvimento com SpriteStacks.

## Performance não é sinônimo de menos draw calls

Instancing e batching podem reduzir submissões, mas também podem
aumentar o tamanho dos batches, a complexidade dos shaders e a
quantidade de trabalho por draw call. Medir o custo total.

## Compatibilidade

Mudanças em formatos de assets, cenas e APIs públicas precisam de
versionamento, testes e estratégia de migração.

## Qualidade visual

LOD, resolução adaptativa, outlines e iluminação podem alterar a
aparência dos assets. Criar testes visuais e permitir configuração por
projeto.

------------------------------------------------------------------------

# 10. Diretrizes para o agente de desenvolvimento

O agente deve trabalhar de forma incremental e baseada em evidências.

## Antes de implementar

1.  Inspecionar o repositório inteiro.
2.  Ler documentação, exemplos e testes.
3.  Identificar a implementação atual de cada recurso listado.
4.  Não assumir que uma funcionalidade está ausente apenas porque foi
    sugerida neste documento.
5.  Verificar a API Flutter GPU disponível na versão suportada.
6.  Mapear dependências entre módulos.
7.  Estimar esforço e risco.
8.  Apresentar um plano de execução priorizado.

## Durante a implementação

-   Fazer alterações pequenas e isoladas.
-   Preservar compatibilidade sempre que possível.
-   Criar testes unitários e de integração.
-   Atualizar exemplos e documentação.
-   Evitar alocações desnecessárias em loops de frame.
-   Centralizar o ciclo de vida dos recursos GPU.
-   Não introduzir dependências pesadas sem justificativa.
-   Não implementar APIs fictícias ou presumir capacidades não
    documentadas.
-   Comparar performance antes e depois.

## Ao concluir cada recurso

Entregar:

-   Resumo da alteração.
-   Arquivos e módulos modificados.
-   Decisões arquiteturais.
-   Testes executados.
-   Resultados dos benchmarks.
-   Limitações conhecidas.
-   Compatibilidade e possíveis breaking changes.
-   Próximos passos recomendados.

## Autonomia e priorização

O agente pode sugerir alterações na ordem proposta, desde que justifique
a decisão com base no código, nas dependências e nos resultados medidos.

Não deve implementar todas as sugestões automaticamente. Primeiro deve
produzir uma auditoria e um plano técnico, identificar o melhor retorno
por esforço e então executar em etapas pequenas e verificáveis.

------------------------------------------------------------------------

# 11. Conclusão e visão de longo prazo

O maior potencial do `flutter_sprite_stack_gpu` está em se tornar um
renderizador 2.5D de alto desempenho para jogos feitos em Flutter.

A recomendação não é transformar o projeto em uma engine completa, mas
construir um ecossistema enxuto e modular em torno do renderizador.

As cinco melhorias que merecem investigação inicial são:

1.  **GPU Instancing:** reduzir repetição de dados e custo de preparação
    em cenários com muitos objetos semelhantes.
2.  **Static/Dynamic Batching:** evitar reconstruir geometria que não
    mudou.
3.  **Render Target Reutilizável:** investigar como reduzir alocações de
    `ui.Image` e pressão sobre memória.
4.  **Sistema de entidades e colisões:** facilitar a construção de
    personagens, NPCs e objetos interativos.
5.  **Animation State Machine:** tornar o controle de animações mais
    prático e robusto.

Uma sexta iniciativa estratégica é criar um editor visual de cenas e
assets.

## Integração com VectorForge Studio

Existe uma oportunidade interessante de integrar esse renderizador a uma
ferramenta de criação de assets como o VectorForge Studio.

A visão seria:

1.  Criar personagens, monstros e cenários na ferramenta de autoria.
2.  Configurar assets, animações, grupos e metadados.
3.  Exportar em um formato independente da engine.
4.  Carregar os assets diretamente no runtime SpriteStack.
5.  Montar cenas e executar os jogos em Flutter.
6.  Permitir integração com Flame, Bonfire ou outros sistemas sem tornar
    essas integrações obrigatórias.

Isso criaria um fluxo integrado de criação de assets, animação, montagem
de cenários e execução, mantendo o runtime independente da ferramenta de
autoria.

## Direção recomendada

**Primeiro medir, depois otimizar; primeiro consolidar o core, depois
ampliar os recursos.**

A melhor evolução será aquela que oferece ganhos comprováveis de
performance e reduz a complexidade para quem desenvolve jogos, sem
comprometer a simplicidade, a modularidade e a compatibilidade do
pacote.

------------------------------------------------------------------------

# 12. Referências para consulta

-   Package: https://pub.dev/packages/flutter_sprite_stack_gpu
-   Flutter Performance Best Practices: https://docs.flutter.dev/perf
-   Flutter GPU: https://docs.flutter.dev/platform-integration/graphics
-   Flutter API: https://api.flutter.dev/

As referências devem ser revisitadas para confirmar a documentação e as
capacidades disponíveis na versão utilizada pelo projeto.
