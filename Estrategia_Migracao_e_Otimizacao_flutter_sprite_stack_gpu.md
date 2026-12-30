# Estratégia de evolução do `flutter_sprite_stack_gpu`
## Handoff para Codex local — Scene Core, Web e otimização de renderização

**Data:** 30/12/2026  
**Repositório:** https://github.com/RafaelBarbosatec/flutter_sprite_stack  
**Package:** https://pub.dev/packages/flutter_sprite_stack_gpu  
**Local do monorepo:** `/home/rafael/Documentos/projects/flutter_sprite_stack`  
**Package GPU:** `packages/flutter_sprite_stack_gpu`  
**Versão de partida:** 0.19.0  
**Branch de trabalho sugerida:** `feat/scene-core-web-backend`

> Este documento é o contexto de continuidade de uma conversa e de uma primeira implementação já realizada. Leia-o junto do código atual. Não é uma ordem para implementar todas as etapas de uma vez. O objetivo imediato é validar a migração para Scene Core em hardware real; somente depois, evoluir a arquitetura e comprovar os ganhos de performance.

---

## 1. Objetivo e estratégia acordada

O proprietário do projeto quer ampliar o suporte do `flutter_sprite_stack_gpu` para Flutter Web e, na sequência, evoluir o renderer para reduzir significativamente o trabalho da CPU, o volume de dados transferido para a GPU por frame e os gargalos de renderização de grandes cenas de sprite stacking.

A ideia inicial foi trocar `flutter_gpu` por `flutter_scene`. A análise levou a uma alternativa mais apropriada: usar **Scene Core como abstração de GPU de baixo nível**, com **Flutter Scene como host responsável pela integração com Flutter**.

Não precisamos converter os sprites em modelos 3D convencionais, gerar glTF ou reconstruir o sistema de cenas em um scene graph do Flutter Scene. O renderer atual já funciona e possui uma semântica 2.5D própria. O objetivo é aproveitar o backend multiplataforma e os recursos modernos da GPU sem perder as vantagens do package.

### Sequência combinada

1. Migrar o backend GPU, mantendo o pipeline visual e a API atual.
2. Demonstrar que a mesma cena funciona em WebGL2 e em Impeller, sem regressão relevante de qualidade, estabilidade ou performance nativa.
3. Medir uma baseline reproduzível da versão original e da versão migrada.
4. Desenvolver otimizações pequenas, isoladas e orientadas pelas medições.
5. Explorar geometria compacta, buffers persistentes, GPU instancing e transferência progressiva do trabalho de projeção/expansão das slices para shaders.
6. Avaliar WebGPU e uma apresentação Web mais eficiente posteriormente, conforme disponibilidade e benefício medido.

**Decisão fundamental:** não misturar uma migração de backend com uma reescrita de geometria. Uma mudança de cada vez facilita detectar regressões, fazer rollback e atribuir corretamente os ganhos de performance.

---

## 2. Arquitetura recomendada

### Visão geral

```text
                  flutter_sprite_stack (core)
   sprites / atlas / cena / projeção / animação / picking / LOD
                               |
                               v
                  flutter_sprite_stack_gpu
    SpriteStackGpuRenderer + batches + shaders + frame uploads
                               |
                      adaptador GPU local
                   lib/src/gpu/gpu.dart
                               |
                         scene_core
                 API de GPU de baixo nível
                               |
                        flutter_scene
                  host, assets e ui.Image
                         /           \
                      Impeller       WebGL2
                  mobile / desktop     Web
                                         \
                                     WebGPU (futuro)
```

### Divisão de responsabilidades

- **Core (`flutter_sprite_stack`):** dados dos sprites e da cena, atlas, grupos, sockets, animação, projeção, ordenação e consultas compartilhadas com o renderer CPU. Manter a lógica reutilizável aqui.
- **GPU package:** batches, organização dos dados de renderização, shaders, gerenciamento dos recursos GPU e performance. Não virar um game engine completo.
- **Scene Core:** abstração de recursos GPU, render passes, pipelines e buffers. É a base técnica do novo backend.
- **Flutter Scene:** integração com Flutter, carregamento de assets/shaders e conversão/apresentação de texturas para `dart:ui.Image`. No nativo, seu adaptador continua usando Impeller/Flutter GPU; portanto a troca não elimina Impeller nem garante automaticamente melhoria de velocidade.

A experiência do consumidor deve continuar independente de Flame/Bonfire: preservar o renderer utilizável em Flutter, Canvas e widgets, incluindo `SpriteStackGpuFrame`. Não acoplar o package a um game engine externo.

---

## 3. Estado da implementação inicial — já realizado

A implementação foi feita numa cópia do repositório GitHub, a partir de:

- Base: `295519368ab4bd0cffb4bb9dbd015d9bdbf34c9e` (main, merge PR #151).
- Branch local: `feat/scene-core-web-backend`.
- Commit produzido: `eb7b10f308d4e57ca796c5442ee0587205984984`.
- Mensagem: `feat(gpu): migrate renderer to Scene Core backend`.
- Entregue ao proprietário como patch `flutter_sprite_stack_gpu_scene_core.patch`. Ele confirmou que conseguiu aplicar o patch em seu ambiente. O hash local pode ser diferente após `git am`; confira o histórico e o diff real.
- O PR não foi publicado naquele momento por falta de autenticação GitHub no ambiente que realizou a migração. Verifique se a branch já foi enviada ou se existe PR antes de criar outro. Não refaça o patch cegamente.

### Dependências escolhidas

```yaml
dependencies:
  scene_core: 0.25.0
  flutter_scene: 0.25.1
  flutter_sprite_stack: ^0.22.0
```

- Flutter mínimo declarado: **3.47.6**.
- Flutter utilizado para validar a migração: **3.50.3**, versão do job GPU do CI.
- A dependência direta de `flutter_gpu` e o uso direto de `flutter_gpu_shaders` para o build hook foram substituídos. O host nativo do Flutter Scene utiliza Flutter GPU internamente.
- Fixamos as duas versões de Scene porque a API GPU de baixo nível necessária ainda não é inteiramente pública/estável. Verifique mudanças de versão conjuntamente, não faça upgrades automáticos sem revalidação.
- A versão do próprio package não foi incrementada; as alterações entram em `Unreleased`.
- O backend Web inicial foi WebGL2. WebGPU não foi validado e não é pré-requisito desta fase.

### Alterações implementadas

| Arquivo ou área | Mudança |
|---|---|
| `pubspec.yaml` | Dependências Scene, plataforma Web, requisitos e assets dos shaders por target. |
| `lib/src/gpu/gpu.dart` | Adaptador único para o backend, encapsulando o import interno de Scene Core. Inicializa o host Flutter e o GPU backend com `FlutterScene.ensureInitialized()` e `initializeGpuBackend()`. Exporta o bridge de textura para imagem e o resolvedor de shader bundle. |
| `lib/src/sprite_stack_gpu_renderer.dart` | Usa o adaptador; carrega o bundle correto para o target; mantém a API de render síncrona após inicialização; libera texturas web ao redimensionar/descartar; usa o formato de cor do backend e configura sampler nearest explicitamente. |
| `lib/src/frame_uploads.dart` | Mantém a estratégia de anel de staging buffers; libera buffers substituídos e ao descartar o renderer. |
| `hook/build.dart` | Usa `buildTargetShaderBundleJson` de Flutter Scene para compilar o manifest `shaders/sprite_stack.shaderbundle.json`. |
| `flutter_scene_generated/` | Estrutura de assets gerados por plataforma: metal iOS, metal desktop, OpenGL ES/Vulkan e OpenGL ES Web. Bundles binários são gerados pela build; não devem ser commitados. |
| `example/web/index.html` | Entrada Flutter Web do exemplo. |
| `example/lib/web_renderer_smoke.dart` | App independente de teste real da GPU no navegador, com asserções explícitas de pixels. |
| `example/tool/check_web_smoke.py` | Serve o app compilado localmente, abre Chromium/Chrome headless e exige o marcador `GPU_SMOKE_OK` no log. |
| `.github/workflows/ci.yml` | Build Web do exemplo e execução automatizada do smoke app de pixels. |
| README, CHANGELOG, docs e skills | Atualizados para a arquitetura e suporte Web inicial. |

### Compatibilidade e detalhes importantes

- `initialize()` segue assíncrono; `render()` e `renderScene()` continuam retornando `ui.Image` de forma síncrona depois da inicialização.
- A API diagnóstica `shaderLibrary` passa a retornar o tipo de Scene Core em vez do tipo do SDK Flutter GPU. É uma pequena incompatibilidade de tipo a documentar.
- No nativo, a imagem pode envolver a textura do render target. No browser, a ponte retorna snapshots. Não assumir apresentação Web zero-copy: investigar o custo da ponte e a sincronização por plataforma.
- O renderer mantém os quatro render targets reutilizáveis por tamanho. No resize, libera os recursos obsoletos pelo host GPU. Preserve o ownership das imagens, ring buffers e o tempo de vida de comandos em voo.
- Os shaders de sprite stacking, sua semântica de projeção, os streams e o algoritmo de batching não foram reescritos nesta etapa.
- **Bug detectado pelos testes:** o default de textura no WebGL2 é linear quando `bindTexture()` não recebe sampler explícito. Isso produziu green/alpha parciais em pixels que deveriam ser sólidos. Corrigimos configurando `SamplerOptions` com nearest no atlas do corpo, outline e footprint. O sampler da textura do chão continua respeitando suas configurações próprias.
- A migração acrescenta o custo de dependência e de compilação dos shaders do Flutter Scene. Até aqui isso é uma decisão consciente de integração, não uma medição de tamanho/tempo de startup. Avalie eventual alternativa de host mais leve somente se necessário.

---

## 4. O que já foi validado e o que ainda não foi

| Item | Resultado |
|---|---|
| Resolução das dependências | OK |
| `dart format` e `dart analyze lib test hook` | OK |
| Testes existentes do package GPU | 118 passaram |
| Testes existentes do exemplo GPU | 31 passaram |
| **Total de testes existentes** | **149 passaram** |
| Build do exemplo Web em release, após a correção do sampler | OK |
| Verificação de compatibilidade Wasm (dry run) | OK; não é teste de execução Wasm |
| Execução WebGL2 no Chrome Headless com renderização por software | OK |
| Validação visual dos modos Sprites, Scene e Stress com 1.000 props | OK; não é benchmark de GPU real nem validação de todos os modos |
| Smoke app Web | `GPU_SMOKE_OK` |
| Smoke app: cor, alpha, cutout transparente, ordem de profundidade, resize e retenção de snapshot anterior | OK |
| Smoke app: `renderScene()` e contador de objeto desenhado | OK |
| Execução do backend nativo em GPU real | **Pendente** |
| Paridade visual completa dos dois backends | **Pendente** |
| Benchmark comparativo em hardware real / desempenho Web | **Pendente** |
| Execução WebGPU, Wasm real e outros browsers | **Pendente** |

Os testes de VM do package são principalmente testes de geometria, batches, lógica e fontes de shaders. Eles não substituem a execução de Impeller num device. O Chrome utilizado no ambiente anterior era software/SwiftShader; seus FPS não constituem referência de performance do projeto.

O smoke app é um app de Flutter real (não um widget test), pois precisa que o build hook rode para o target Web e que os assets corretos estejam disponíveis. O CI agora tem esse caminho; confirmar o resultado real do CI após abrir PR.

---

## 5. Primeira ação do Codex no ambiente local

Não começar pela implementação de instancing. Primeiro conferir o estado do repositório:

```bash
cd /home/rafael/Documentos/projects/flutter_sprite_stack
git status
git branch --show-current
git log -8 --oneline
git remote -v
flutter --version
flutter devices
```

Verifique as instruções `AGENTS.md` existentes e o estado do código. Leia `packages/flutter_sprite_stack_gpu/ROADMAP.md`, a proposta anterior, o changelog e os arquivos da migração. Não descarte alterações locais nem execute reset, rebase, force push ou reaplique o patch sem necessidade. Use branch e commits pequenos.

### Validação automatizada

A partir do package GPU:

```bash
cd packages/flutter_sprite_stack_gpu
flutter pub get
dart format --output=none --set-exit-if-changed .
dart analyze lib test hook
flutter test

cd example
flutter pub get
dart analyze lib test
flutter test
flutter build web --release --no-web-resources-cdn
```

Para executar manualmente o exemplo Web:

```bash
flutter run -d chrome
```

Para validar pixels do backend Web:

```bash
flutter run -d chrome -t lib/web_renderer_smoke.dart
```

Ou usar o mesmo teste automatizado do CI (requer Python 3 e Chrome/Chromium):

```bash
flutter build web --release --no-web-resources-cdn \
  --target lib/web_renderer_smoke.dart --output=build/web_smoke

python3 tool/check_web_smoke.py build/web_smoke
```

O resultado esperado é `GPU_SMOKE_OK`. A variável `CHROME_EXECUTABLE` permite apontar para o binário de navegador.

### Validação nativa e manual

- Executar o exemplo em pelo menos um Android com GPU real e Impeller habilitado; se possível, também Linux desktop, macOS/iOS e Windows em dispositivos disponíveis.
- Rodar em profile/release, e usar debug para investigar eventuais falhas. Exemplo: `flutter run -d ID_DO_DEVICE --profile`.
- Executar no Chrome do computador local, confirmando que o dispositivo usa aceleração de hardware.
- Comparar a mesma cena e parâmetros da versão anterior (Flutter GPU) com a versão migrada (Scene Core/Impeller); realizar em worktrees separadas para não sobrescrever o trabalho atual.
- Conferir Sprites, Scene, Stress, Drive, Place, Field, Village, rotações, zoom, diferentes pitches, sombras, outlines, recortes, animações, partículas, grupos/sockets, picking, texturas de chão, resize e ciclo de vida / descarte.
- Verificar a renderização nos três modos de pixel art: `GpuPixelArt.off`, `soft` (default) e `grid`.
- Para casos complexos, usar capturas/reference goldens e tolerância documentada quando houver diferenças legítimas de rasterização (sem esconder regressões de cor, posição, depth, alpha ou silhouette).
- Confirmar os limites mínimos de Flutter/dispositivo efetivamente suportados. Testar o build de um app consumidor do package, não apenas o exemplo.

**Gate 1:** só seguir para a próxima fase quando os testes passarem, a renderização nativa e Web forem aceitas pelo proprietário, e as diferenças significativas de performance ou fidelidade forem compreendidas. Abrir PR de migração (draft até validação), não fazer merge enquanto houver pendências.

---

## 6. Avaliação técnica da implementação atual

### 6.1. O que já está correto

O atual renderer é uma boa solução para sprite stacking com baixo número de draw calls, pixel art e oclusão por profundidade. Não é um caso de renderizar um widget ou fazer um draw call separado para cada slice.

O fluxo, simplificado:

1. O core projeta os objetos, aplica culling/LOD, ordenação, depth e outros aspectos da cena.
2. `GpuSceneBatch` prepara os fluxos de geometria para o renderer.
3. `SliceQuadBatch` transforma cada slice visível num quad texturizado em coordenadas de tela.
4. O renderer usa atlas de texturas (e footprint atlas), batches reutilizados, buffers em anel e um render target color + depth.
5. O submit agrupa a cena em draw calls/passes: backdrop e piso, sombras, outline, corpo dos sprites e partículas, conforme presentes. O outline reutiliza o stream e faz quatro draws deslocados, em vez de reconstruir quatro quads na CPU.
6. A GPU desenha os fragmentos, trata depth/alpha, e a imagem é disponibilizada ao Flutter.

O problema principal a investigar é que **os dados dos vértices são reconstruídos e retransferidos à GPU em todo frame**, inclusive em muitos casos em que apenas câmera/transformação/tempo mudou. Já existe reaproveitamento de alocações; não confundir reutilização de buffers com reutilização do conteúdo de geometria.

### 6.2. Custo teórico da geometria na 0.19.0

O layout atual em `slice_quad_builder.dart` tem:

- `kSpriteStackVertexFloats = 24` (96 bytes por vértice).
- `kSpriteStackVerticesPerSlice = 6` (dois triângulos, sem index buffer).
- São **576 bytes por slice desenhada somente no stream do corpo**.
- O outline possui seu próprio stream de um quad por slice quando habilitado; ele pode aproximadamente dobrar o volume desse tipo de dado transferido, antes de sombras, piso, uniforms etc. Os quatro draws de outline reutilizam seu stream, mas geram trabalho de vértices e fragmentos na GPU.

Exemplo teórico de 1.000 objetos * 24 slices efetivamente desenhadas (sem culling/LOD):
- Corpo: 24.000 quads, 144.000 vértices, 13.824.000 bytes (~13,8 MB) por frame.
- Corpo + outline, se todos os objetos forem contornados, ~27,6 MB de stream por frame.
- A 60 FPS, o corpo sozinho equivaleria a ~829 MB/s de dados de vértices construídos/enviados por segundo, se todo esse stream fosse reescrito. Isso é uma estimativa lógica do layout, não medição do tráfego físico de barramento: a quantidade real depende de slice LOD, culling, máscaras/oclusão, passes, buffers, backend e hardware.

Dados compartilhados pelos seis vértices (tint, depth, cutout, bounds, gradiente, grid, entre outros) podem ser representados de forma muito mais compacta em uma estrutura por slice, por objeto ou por asset. **Este é um alvo mais interessante do que reduzir draw calls que já são agrupadas.**

### 6.3. Por que Scene Core é interessante para a próxima etapa

O acesso ao código-fonte de `scene_core 0.25.0` confirmou a existência das seguintes APIs de baixo nível:

- `GpuContext.createRenderPipeline(..., vertexLayout: ...)`
- `VertexLayout`, `VertexBuffer`, `VertexAttribute` e `VertexStepMode.instance`
- `RenderPass.bindVertexBuffer(bufferView, slot: ...)`
- `RenderPass.draw(vertexCount, instanceCount: ...)`
- `RenderPass.drawIndexed(indexCount, instanceCount: ...)`

No backend WebGL2 há suporte a atributos com divisor por instância e draws instanciados; no host Impeller do Flutter Scene as chamadas são encaminhadas ao SDK Flutter GPU. **Isso é evidência de disponibilidade da API, não de funcionamento ou ganho nas plataformas reais do projeto.** Faça uma prova de conceito e valide as capacidades em cada alvo e versão mínima.

A API de baixo nível de Scene Core está hoje sob `src/gpu/`. Confinar esse acoplamento ao adaptador existente. Avaliar uma API pública oficial/mais estável assim que estiver disponível.

---

## 7. Roadmap de otimizações — depois da migração validada

Estas são hipóteses e opções técnicas, não funcionalidades já implementadas nem promessa de velocidade. O Codex deve adaptar a ordem com base nas métricas; cada fase deve produzir uma mudança mensurável, testável e reversível.

### Fase 0 — Baseline e instrumentação (obrigatória)

Prioridade máxima. Comparar o commit-base Flutter GPU e a branch Scene Core em cenários reproduzíveis. Usar o job existente de Stress/bench; consultar `ROADMAP.md` para os resultados históricos, que não são baseline da versão migrada.

Separar custos por etapa:
- Projeção, culling, sorting e LOD.
- Construção dos streams CPU.
- Upload/overwrite/flush e bytes de vertex/index/instance/uniform buffers.
- Encode/submit da GPU; quando houver suporte, tempo real de GPU.
- Conversão/apresentação do render target em `ui.Image` e composição Flutter.
- Alocações, GC, RSS/memória GPU estimada e crescimento ao longo de sessões.

Critério: medir p50/p95 (e p99 para stutter), não só FPS médio. Usar o mesmo target, mesmos objetos, câmera, nível de qualidade, resolução, build mode e hardware. Fixar seed/estado da cena para que os contadores de objetos/slices visíveis sejam comparáveis.

### Fase 1 — Reduzir trabalho redundante sem trocar o modelo de projeção

Complexidade: baixa a média; primeiro atacar o que os benchmarks apontarem.

- Auditar alocações de uniforms temporários, typed data, listas e snapshots de partículas; manter buffers reutilizáveis onde seguro.
- Separar dados estáticos, alterações esparsas e dados dinâmicos.
- Reutilizar dados projetados de props estáticos quando câmera, viewport, asset/frame, transform, LOD, pixel art, cutout, profundidade/ordem ou outros parâmetros que afetam o stream não mudaram.
- Invalidar caches explicitamente; não usar cache global sem limite. Se a câmera se mover, o cache de screen-space pode perder utilidade. Não confundir isso com persistência de geometria em espaço local/world-space.
- Estudar index buffer estático para quads (quatro vértices e seis índices em vez de seis vértices repetidos). Pode ser uma etapa intermediária de compactação; verificar limites de índices 16/32 bits, agrupamento e offset do draw. Comparar com instancing, pois ambas alternativas atacam parte do mesmo custo.
- Aplicar dirty ranges em buffers apenas se o backend/lifetime suportar corretamente; adotar política de crescimento/renovação e release.

Aceitação: mesma saída visual e dados de cena que o renderer de referência, redução real de upload/CPU/GC nos cenários apropriados, sem piora material nas cenas pequenas.

### Fase 2 — Prova de conceito: slice instancing e quad unitário

Complexidade: média a alta. **Priorizar uma POC pequena**, não a reescrita completa.

O primeiro experimento recomendado é instanciar um quad unitário compartilhado para representar cada slice visível. Manter inicialmente as decisões de câmera, culling, sorting, depth, LOD e projeção necessárias no CPU. O shader expande cada quad usando um registro compacto de slice – em vez de enviar seis cópias redundantes dos atributos.

```text
Slot 0: quad unitário estático (4 vértices/6 índices ou 6 vértices)
Slot 1: stream por slice (stepMode = instance)
         | origem/eixos ou dados equivalentes da projeção
         | UV bounds, grid/gradiente, depth, tint
         | cutout/flags e parâmetros necessários ao efeito
         v
     vertex shader gera os cantos
         |
     rasterização, depth e fragment shader
```

Esboço de draw (ilustrativo; adaptar à API e ao layout refletido pela versão utilizada):

```dart
pass.bindVertexBuffer(unitQuadView, slot: 0);
pass.bindVertexBuffer(sliceInstancesView, slot: 1);
pass.draw(6, instanceCount: visibleSliceCount);
// Variante indexada, se validada:
// pass.bindIndexBuffer(...);
// pass.drawIndexed(6, instanceCount: visibleSliceCount);
```

Não fixar antecipadamente o stride final do registro nem assumir redução de exatamente 6x. Determiná-lo com layout dos shaders, alinhamento, limites de atributos dos backends e necessidade real de dados.

Primeiro implementar somente o **corpo** para um conjunto reduzido de fixtures. Depois validar:
- ancoragem, yaw/pitch/roll, motion, escala, spacing;
- UVs, atlas, bounds, grid/soft/off e nearest;
- ordem de profundidade, transparência, cutout/dissolve e culling;
- mesmas contagens de objetos/slices e imagem de referência.

Conservar o caminho legado como referência ou fallback temporário, de preferência por opção experimental interna sem adicionar complexidade desnecessária ao consumidor. Medir o crossover em cenas pequenas e grandes. Se não houver ganho ou algum backend não suportar a abordagem, reavaliar.

O ganho esperado é reduzir bytes transferidos e processamento CPU, **não multiplicar a redução de draw calls**, já baixos no renderer anterior.

### Fase 3 — Geometria persistente de stack e expansão/projeção no shader

Complexidade: alta. Só iniciar se Fase 2 tiver benefício comprovado e o custo de projeções/geração de registros continuar relevante.

A ideia mais sofisticada é separar três classes de dados:
- **Por asset/stack/frame:** dados estáveis de slice, altura local, bounds e coordenadas de atlas. Criar/upload uma vez e manter na GPU.
- **Por objeto/instância:** posição, yaw, escala, altura, tint, animation frame, motion, cutout, layer/depth, LOD e demais propriedades variáveis. Atualizar somente dados alterados quando possível.
- **Por frame/câmera:** viewport, transformações/projeção, parâmetros de cena e tempo.

Daí o vertex shader pode gerar os cantos e projetar as slices utilizando os dados persistentes e os parâmetros da instância/câmera. O core ainda é responsável pelas decisões semânticas da cena — picking, ordenação, culling e LOD — até que uma alternativa equivalente seja provada.

Opções a investigar:
1. Instancing por slice compacta, como Fase 2, mantendo projeção CPU.
2. Mesh/stream local por stack/frame/LOD, persistente na GPU; instanciar props que compartilham geometria e material compatíveis.
3. Geração de quad a partir do índice de vértice/instância e tabela de metadados dos assets, se a compatibilidade Shader e WebGL2 permitir.
4. No futuro, storage buffers/compute/indirect draws no backend que os suportar. Não tornar esses recursos requisito de WebGL2. WebGL2 pode requerer atributos instanciados, uniforms ou lookup textures, sob limites específicos; validar antes de escolher.

Atenção: mudar para um draw por asset/frame/LOD em cenas muito variadas pode aumentar draw calls e trocas de estado. Comparar grouping com o stream de slices compactas em batch único. A melhor arquitetura pode ser híbrida conforme o workload.

**Nota sobre o ROADMAP.md existente:** ele registrou anteriormente (2026-12) que camera-in-shader/instancing não entrariam naquela wave, por complexidade e risco. A decisão posterior do usuário foi explorar essa oportunidade agora que adotamos Scene Core, **após validar backend e baseline**, não reverter imediatamente a decisão nem ignorar os motivos anteriores.

### Fase 4 — Outline, sombras e fill rate

Reaproveitar buffers melhora CPU, mas não elimina o overdraw. O outline atual usa um único quad no stream por slice e quatro draws deslocados, ou seja, ainda concentra trabalho GPU. Medir com outline/shadow ligados e desligados.

Alternativas a avaliar separadamente:
- Outlines pré-dilatados no atlas/uma textura ou máscara por stack, preservando a definição do contorno e seu depth.
- Shader de borda (amostragem de vizinhos/alpha) com padding UV para impedir bleed. Um draw a menos não garante ganho se o fragment shader ficou caro.
- Cache/bake de footprints e sombras estáticas, respeitando anchor, luz/sombra, grupo, altura, alpha e comportamento do cutout.
- Redução de overdraw e uso adequado do depth buffer, preservando a ordem das transparências.
- LOD adaptativo de outline/shadow somente como opção de qualidade, não mudança silenciosa.

Qualquer alternativa precisa parecer igual ou ter alteração visual explicitamente aprovada e configurável.

### Fase 5 — Mundo grande, LOD e apresentação Web

Só avançar após identificar o gargalo dominante. O ROADMAP e a proposta anterior já trazem outras melhorias que continuam válidas:
- Culling hierárquico por chunks/células, world bounds e atualizações incrementais.
- LOD de slices, objetos e qualidade adaptativa com hysteresis, evitando popping e oscilação excessiva.
- Multi-page atlas/streaming, se o limite de textura ou memória for relevante; atlas atual continua bom para os casos comuns. Medir custo de agrupamento por página.
- Render target adaptativo, mantendo nitidez de pixel art e projetando/pickando no tamanho correto.
- Reduzir o custo de alocação/cópia/apresentação de imagens Web. Medir primeiro a ponte Scene -> Flutter `ui.Image`. Investigar APIs de apresentação disponíveis sem quebrar o contrato atual, ownership ou integração Canvas.
- WebGPU: POC futura, verificação de capacidades, fallbacks, formato de shaders, suporte de browsers, métricas comparáveis. Separar de WebGL2 e nunca eliminar o backend amplamente compatível prematuramente.

Não implementar sistemas de gameplay/editors/engine junto a essa investigação do renderer. Recursos de gameplay compartilhados pertencem ao core e devem seguir a sua própria trilha.

---

## 8. Benchmarks e critérios de aceitação

### Casos

| Caso | Cena / volume | O que ajuda a isolar |
|---|---|---|
| A | Stress atual, 250 / 500 / 1.000 / 2.000 / 5.000 props; árvore/casa/robô repetidos | custo de batches, upload, instanciação, culling |
| B | 500 personagens animados, diferentes frames | atualização de dados, atlas, animação, GC |
| C | Até 10.000 props mistos, mundo maior que viewport | culling/chunks, geometria persistente e grouping |
| D | Até 2.000 partículas e efeitos | streams dinâmicos, fill rate, transparência |
| E | Cena pequena e UI real do jogo | latência, overhead e regressões no caso típico |
| F | Resize, mudança de câmera, pausa, resume e descarte repetido | lifetime de recursos e estabilidade |

Os casos B–D de alto volume são cenários-alvo da proposta anterior, não afirmação de que seus presets já existam. Criá-los incrementalmente quando as features necessárias forem relevantes.

### Matriz

- Android real de entrada/intermediário e, se disponível, outro mais potente.
- Desktop com GPU real (Linux/Windows/macOS conforme disponibilidade).
- Chrome/Chromium WebGL2 acelerado; Firefox e Safari quando disponíveis.
- iOS/macOS com Impeller conforme dispositivos disponíveis.
- WebGPU/Wasm real em teste separado, em etapa futura.
- Registrar device, GPU/driver, SO, browser, Flutter/Dart, versão do Scene Core/Flutter Scene, git SHA, build mode, resolução do render target/viewport e qualidade visual.

### Protocolo

- Usar o bench já disponível no modo Stress (historicamente 10 frames de warm-up + 120 medidos) e ampliar se necessário. Repetir execuções, mesma seed/estado e câmera.
- Medir com/sem culling, LOD, outline/sombra em comparações separadas e equivalentes.
- Registrar `GpuSceneStats`: drawn, culled, behindCamera, tooSmall, slicesDrawn, slicesTotal, inkQuads, shadowed, ground e partículas.
- Capturar elapsed CPU, tempos por etapa, tempo de GPU quando realmente mensurável, mediana e percentis de frame time, FPS, bytes de upload/frame, draw calls e memória/alocações.
- O bench sem composição não mede o tempo completo do frame do app. Medir também a experiência ao vivo, incluindo composição Flutter.
- Observar que stress com 5.000 objetos no mundo pode ter menos de 1.000 visíveis após culling. Nunca comparar apenas o total nominal de objetos.
- Orçamento teórico de 60 FPS: ~16,67 ms por frame completo. Uma meta, não uma garantia; parte desse tempo pertence ao jogo e ao Flutter.

Modelo de registro:

| Commit / backend | Cenário e qualidade | Drawn / slices | CPU p50/p95 (ms) | GPU p50/p95 (ms ou N/D) | Frame p50/p95 (ms) | Upload/frame | Memória | Observação |
|---|---|---|---|---|---|---|---|---|
| Original / Impeller | A | | | | | | | |
| Scene Core / Impeller | A | | | | | | | |
| Scene Core / WebGL2 | A | | | | | | | |
| Experimento / backend | A | | | | | | | |

Critérios para considerar uma fase pronta:
1. Passar os testes automatizados existentes e novos, incluindo smoke Web real.
2. Preservar API pública e comportamento visual/semântico ou documentar e obter aprovação para diferenças específicas.
3. Confirmar funcionamento nativo e Web no escopo prometido.
4. Apresentar antes/depois com rendimento e memória; não aceitar apenas melhoria de uma métrica que ocasionou regressão maior em outra.
5. Não introduzir leaks, escrita em buffers ainda em uso, quadros corrompidos ou recursos esquecidos no resize/dispose/context loss.
6. Atualizar o roadmap com resultado real, limitações e próximos passos. Aprovar com o proprietário antes de merge/release.

---

## 9. Mapa de arquivos e pontos de estudo

Dentro de `packages/flutter_sprite_stack_gpu`:

| Área | Arquivos |
|---|---|
| Entrada pública | `lib/flutter_sprite_stack_gpu.dart` |
| Orquestração GPU / inicialização / targets / render | `lib/src/sprite_stack_gpu_renderer.dart` |
| Adaptador Scene | `lib/src/gpu/gpu.dart` |
| Quads, layout e pixel art | `lib/src/slice_quad_builder.dart` |
| Projeção, agrupamento, depth/culling/LOD, estatísticas | `lib/src/gpu_scene_batch.dart` |
| Uploads e buffers de staging | `lib/src/frame_uploads.dart` |
| Footprints e sombras | `lib/src/footprint_atlas.dart`, `slice_quad_builder.dart` |
| Background, piso e partículas | `lib/src/gpu_backdrop_batch.dart`, `ground_quad_batch.dart`, `solid_quad_batch.dart` |
| Cutouts | `lib/src/cutout_uniform.dart` |
| Widget e ciclo de vida de imagens | `lib/src/gpu_frame.dart` |
| Shaders | `shaders/`, em especial `slice.vert`, `slice.frag`, shader de ink e manifest |
| Build hook e assets | `hook/build.dart`, `pubspec.yaml`, `flutter_scene_generated/` |
| Exemplos e bench | `example/lib/main.dart`, `example/lib/village_page.dart` e outros modos |
| Smoke Web | `example/lib/web_renderer_smoke.dart`, `example/tool/check_web_smoke.py` |
| Unidade e regressões | `test/`, `example/test/`, CI do monorepo |
| Roadmap e propostas | `ROADMAP.md`, `Proposta_Evolucao_flutter_sprite_stack_gpu.md`, `CHANGELOG.md`, `README.md` |

Referências técnicas para consultar:
- https://pub.dev/packages/scene_core
- https://pub.dev/packages/flutter_scene
- https://pub.dev/packages/flutter_sprite_stack_gpu
- Código das versões fixadas de Scene Core e Flutter Scene no cache do Pub (API pode mudar em outras versões): `scene_core/lib/src/gpu/api/backend.dart`, `scene_core/lib/src/gpu/api/vertex_layout.dart`, `scene_core/lib/src/gpu/web/webgl/render_pass.dart`, e host Impeller em `flutter_scene/lib/src/gpu/impeller/impeller_backend.dart`.
- Documentação do projeto e `docs/strategy/core-and-gpu.md`: contexto histórico; conferir sempre contra a implementação atual.

---

## 10. Organização do trabalho com PRs

Não publicar versões nem promover o package como totalmente validado para todas as plataformas antes dos testes em hardware real.

- **PR 1:** apenas migração Scene Core + WebGL2 e correções de compatibilidade. Draft até validação de hardware e CI.
- **PR 2:** instrumentação de baseline e melhorias simples de reutilização/dirty cache que as métricas justificarem.
- **PR 3:** POC de slice instancing / expansão do quad por shader, inicialmente experimental.
- **PRs seguintes:** promover ou rever a POC, geometria persistente, projeção parcial ou total no shader, outline/overdraw e demais itens conforme resultados.
- PRs pequenos, com descrição do problema, mudança, teste, métrica, riscos e rollback. Evitar regressão de funcionalidades e grandes refactors fora do escopo.
- Manter o README, changelog, documentação e skills atualizados junto de mudanças públicas. Nunca afirmar ganho de performance sem medir.

### Checklist imediato

- [ ] Confirmar a branch e o estado local depois de aplicar o patch.
- [ ] Verificar diff e revisar adaptador, shaders por target e disposição de recursos.
- [ ] Executar os testes, CI e smoke app.
- [ ] Testar o exemplo no Chrome acelerado e no Android/nativo real com Impeller.
- [ ] Comparar imagens e funcionalidades importantes.
- [ ] Rodar baseline Flutter GPU original vs Scene Core nativo e registrar a Web.
- [ ] Abrir/atualizar PR da migração com os resultados e riscos.
- [ ] Obter aprovação do proprietário para avançar.
- [ ] Selecionar e implementar a primeira otimização apoiada pelos dados.

---

## 11. Instrução inicial para o Codex

> Você está trabalhando no monorepo flutter_sprite_stack. Leia este documento e as instruções locais do projeto. A migração inicial de flutter_sprite_stack_gpu de Flutter GPU direto para Scene Core + Flutter Scene já foi implementada, aplicada pelo proprietário e passou em testes de geometria e smoke Web. Não reescreva o renderer nem altere o modelo de cena agora. Confira o estado real da branch, teste em Chrome acelerado e no hardware nativo disponível, documente limitações e compare o desempenho com o commit-base. Reaproveite o bench do exemplo e adicione instrumentação quando necessário. Apresente ao proprietário os resultados de validação e as opções de otimização com trade-offs. Somente após aprovação da migração, faça experimentos incrementais de compactação/reuso da geometria e de GPU instancing, preservando a API, o visual pixel art e o suporte WebGL2, com testes, métricas e commits revisáveis. Não faça merge, force push ou release sem autorização.

**Conclusão:** o caminho atual já é tecnicamente sólido para desenhar sprite stacks em batches e não precisa ser descartado. O Scene Core oferece uma base multiplataforma que torna possível explorar modos mais eficientes de representar os dados de cada slice e instância. O objetivo é tornar a GPU responsável por mais do trabalho repetitivo, sem sacrificar a semântica visual ou a portabilidade. O tamanho dos ganhos dependerá do gargalo real; validar antes e medir depois é a estratégia central.
