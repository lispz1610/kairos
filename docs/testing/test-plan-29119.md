# Plano de Testes — Kairos (ISO/IEC/IEEE 29119)

Plano formal de testes do **Kairos — Planejador Adaptativo de Viagens Multicidades**, alinhado às normas **ISO/IEC/IEEE 29119** (Partes 2 e 3), **ISO/IEC 25010** (Qualidade de Produto) e **ISO/IEC 5055** (Qualidade Estrutural de Código), preservando os termos canônicos de `GLOSSARY.md` e os registros de arquitetura em `docs/adr/`.

---

## 1. Escopo e objetivos

Validar funcionalmente e estruturalmente o núcleo algorítmico (`src/core/`), os adaptadores de infraestrutura e HTTP (`src/adapters/`), a rastreabilidade de requisitos (`RF01`–`RF14`) e a coerência docs-as-code do repositório.

**Em escopo**

- Domain model e invariantes temporais de Viagem, Etapa de Viagem, Dia de Viagem (com `TripDay.urban_mode` restrito a `UrbanMode`: `walking` e `driving`), Dia de Troca de Hospedagem e Conexão Interurbana (`InterCityConnection.modal` canônico via `TransportMode`, compatibilidade com alias legado `mode` sem duplicação de estado, `departure_datetime` e Margem de Embarque `boarding_cutoff_minutes`) em `src/core/domain/models.py`.
- Solver OPTW e otimização do Roteiro dentro da Janela de Disponibilidade, respeitando Slots de Refeição e o Deslocamento parametrizado pelo Modal Urbano (`25.0` km/h em `driving` e `5.0` km/h em `walking` via `urban_mode_speed_kmh`), além do uso de `POI.stay_duration_minutes` como Tempo de Permanência padrão quando não há ajuste explícito (`src/core/solvers/optw.py`).
- Serviços de Perfil de Preferência, Curadoria (com injeção explícita de `PlacesPort` em `CurationService`), Parser Seguro de Links (com injeção explícita de `UrlFetcherPort` e `CurationService` em `LinkParserService`), Refeições/Estimativa de Gastos, Deslocamento em Cascata, Replanejamento (com bloqueio direto de Slots de Refeição futuros reservados via `reserved_meal_slots` e `reserved_future_stops`) e Exportação em Markdown (`src/core/services/`).
- Eventos de Contingência tipados e orquestração HTTP do Replanejamento (`src/core/domain/events.py`, `src/adapters/web/contingency.py`, `POST /api/trip/replan`), além de `POST /api/trip/optimize` com `OptimizeRequest.urban_mode` opcional.
- Validação estrita e unificada de Backup JSON em `src/adapters/web/backup.py` (`validate_backup_payload` com `Trip.model_validate(payload, strict=True)` e `collect_unknown_fields`, sem classes espelho em `app.py`).
- Adaptadores HTTP (`SafeHttpFetcher` / `PinnedIPTransport` sem supressões `# type: ignore`) e adaptadores de Ponto de Interesse (POI), incluindo proteção SSRF, Modo Offline Replay e cache SQLite isolado por caso nos testes (`src/adapters/`).
- Interface web FastAPI (`src/adapters/web/app.py`), template `src/adapters/web/templates/index.html` e verificação offline das funções JavaScript de Replanejamento da timeline em `tests/integration/web_replan_behavior.cjs` (`node --test` + `node:vm`).
- Gate de qualidade `verify_quality.sh` em 7 etapas rápidas (e estágio opcional `--full` com `mutmut` em `src/core/`), validadores docs-as-code e de rastreabilidade (`scripts/`), com utilitário compartilhado `scripts/quality_cli_common.py`, complexidade ciclomática `< 10` e `0` supressões `type: ignore` em `src/`.

**Fora de escopo (declarado)**

- Testes de interface gráfica em navegador real (Selenium/Playwright); conforme ADR 0002, a camada web é verificada por contratos HTTP (`TestClient`), por asserções sobre a estrutura do HTML servido e por execução offline do JavaScript da timeline em `node:vm`, sem automação E2E em navegador.
- Testes de carga, desempenho e penetração automatizados.
- Execução interativa em navegador real para downloads/uploads no seletor de arquivos e inspeção da persistência em `localStorage`. Estão em escopo os contratos HTTP, a estrutura HTML que declara chaves, controles, ações, endpoints e mensagens dos fluxos de Deslocamento em Cascata e Backup JSON, bem como o comportamento JavaScript do Replanejamento em `node:vm` (§5.5, §5.6, §8). A interação em navegador real permanece registrada como lacuna parcial em §8.

---

## 2. Estratégia em camadas

A estratégia segue o modelo em camadas da ISO/IEC/IEEE 29119-2, com pirâmide invertida em direção à maior retroalimentação. A suíte consolidada reúne **259 casos `pytest`** em **35 arquivos Python** e **3 verificações JavaScript (`node:test`)** em `tests/integration/web_replan_behavior.cjs`:

| Camada | Diretório / Alvo | Volume observado | Objetivo principal | Técnica dominante |
| --- | --- | --- | --- | --- |
| **Unitário** | `tests/unit/` | 20 arquivos, 166 casos | Invariantes de domínio (`TripDay`, `InterCityConnection`, `TransportMode`, `UrbanMode`), regras de serviço, parser SSRF, Replanejamento e contratos dos CLIs de qualidade. | Particionamento em classes de equivalência, análise de valor limite, parametrização, injeção de portas. |
| **Integração** | `tests/integration/` | 10 arquivos Python (75 casos) + `web_replan_behavior.cjs` (3 casos `node:test`) | Contratos HTTP da aplicação FastAPI (`POST /api/trip/replan`, `POST /api/trip/optimize`, prévia/aplicação do Deslocamento em Cascata e `POST /api/trip/backup/validate`), estrutura HTML, composição solver + adaptadores, isolamento SQLite e runtime JS da timeline via `node:vm`. | Casos de teste de interface (request/response), asserções de estrutura HTML, execução em `node:vm`, partições de entrada inválidas. |
| **Propriedade** | `tests/property/` | 3 arquivos, 5 propriedades | Invariantes universais que devem valer para qualquer entrada gerada (OPTW, monotonicidade do Perfil de Preferência, Deslocamento em Cascata e round-trip JSON). | Property-Based Testing com `hypothesis`. |
| **Contratos raiz** | `tests/test_*.py` | 2 arquivos, 13 casos | Contrato do marcador `@pytest.mark.requirement` (`test_requirement_marker_spec.py`) e contratos de `InterCityConnection` / `ScheduleService` (`test_ticket_34_spec.py`). | Inspeção de marcadores e contratos documentais/esquema. |
| **Mutação** | `src/core/` (alvo) | Executado em `--full` | Avaliar a eficácia das camadas anteriores por mutantes sobreviventes. | Teste de Mutação com `mutmut` (modo `--full` com perfil `KAIROS_MUTATION=1`). |
| **Qualidade estática** | `verify_quality.sh` + `pyproject.toml` | Gate contínuo (7 etapas) | Garantir estilo, tipagem estrita (`0` `type: ignore`), complexidade ciclomática `< 10` e cobertura (`>= 85%`). | `ruff`, `mypy --strict`, `radon cc -s src` e `pytest --cov`. |
| **Docs-as-code** | `scripts/` + `tests/unit/` | 3 validadores/geradores | Verificar coerência entre documentação, código e matriz de rastreabilidade. | Testes de CLI com árvores isoladas (`tmp_path`) e execução dos validadores. |

A camada de mutação não produz casos de teste novos: ela pontua a eficácia das demais. Um mutante sobrevivente em `src/core/` é tratado como um defeito de cobertura a ser corrigido com um novo caso de teste nas camadas unitária ou de propriedade.

---

## 3. Critérios de entrada e saída

### 3.1 Critérios de entrada (entry criteria)

- Código-fonte e testes presentes no worktree, com dependências de desenvolvimento instaladas (`pytest`, `pytest-cov`, `hypothesis`, `ruff`, `mypy`, `radon`, `mutmut`) e `Node.js` disponível para execução de `tests/integration/web_replan_behavior.cjs` via `node --test` (caso o binário `node` esteja ausente no ambiente, o wrapper `pytest` aplica `pytest.skip`).
- Requisitos RF01–RF14 e vocabulário canônico disponíveis para derivação de casos de teste.
- Variável `GOOGLE_MAPS_API_KEY` **ausente** para execução determinística em Modo Offline Replay (ADR 0005); quando presente, a suíte deve continuar independente de rede via injeção de portas.
- Ambiente Python 3.12 (alvo de `ruff`/`mypy`) e `PYTHONPATH` com a raiz do repositório.

### 3.2 Critérios de saída (exit criteria)

O gate unificado `verify_quality.sh` (7 etapas no modo rápido e estágio adicional em `--full`) define a condição de conclusão:

1. `ruff check src tests` sem violações de estilo, imports e lint (`E`, `F`, `W`, `I`).
2. `mypy --strict src` sem erros de tipagem (e sem supressões `# type: ignore` em `src/`).
3. `radon cc -s src` sem função ou método com complexidade ciclomática `>= 10` (validado pelo gate sobre todos os blocos retornados).
4. `pytest --cov=src --cov-report=term-missing --cov-fail-under=85` com cobertura `>= 85%` e todos os casos aprovados.
5. Rastreabilidade RF × teste (§7) com os requisitos obrigatórios RF01–RF08 integralmente cobertos por ao menos um caso de teste existente e nenhum marcador apontando para RF inexistente na especificação (incluindo RF09–RF14), verificada pelo gate com `python scripts/validate_traceability.py --spec docs/especificacao-requisitos-funcionais.md --root .`.
6. Matriz RF01–RF08 fiel à suíte, verificada pelo gate com `python scripts/generate_traceability_matrix.py --plan docs/testing/test-plan-29119.md --spec docs/especificacao-requisitos-funcionais.md --root . --check`. Validador e gerador compartilham a coleta de marcadores e títulos em `scripts/quality_cli_common.py`, por importação normal do módulo.
7. Coerência docs-as-code, verificada pelo gate com `python scripts/validate_docs_as_code.py --plan docs/testing/test-plan-29119.md --handoff docs/HANDOFF.md --root .`, com Eventos de Contingência, Replanejamento e `verify_quality.sh` descritos como entregues.
8. No modo `--full`, `mutmut` executado em workspace isolado sobre `src/core/` (`KAIROS_MUTATION=1`), exibindo o resumo consolidado via `mutmut export-cicd-stats` como critério de monitoramento/evidência sem corte mínimo automático no gate (§5.4).

O gate `verify_quality.sh` está entregue e deve ser executado antes de cada commit ou PR. Qualquer falha nas etapas 1–7 bloqueia o avanço; argumentos inválidos ou extras exibem a ajuda de uso em `stderr` e retornam código de saída `2`.

---

## 4. Ambiente Offline Replay

Conforme ADR 0005, a chave `GOOGLE_MAPS_API_KEY` é injetada apenas por variável de ambiente. Na ausência dela, o adaptador de Ponto de Interesse (POI) entra em **Modo Offline Replay**, servindo dados pré-gravados de `src/adapters/places/fixtures/catalog.json` para as cidades de demonstração **São Paulo** (3 Listas de Curadoria: *Guia Michelin*, *Cafeterias Especiais & Specialty Coffee*, *Padarias & Docerias Artesanais*) e **Lima** (2 Listas de Curadoria: *Latin America's 50 Best Restaurants*, *Especialidades de Café em Miraflores & Barranco*). Isso garante que:

- a suíte rode com **zero credenciais** e **zero conectividade externa**;
- a banca examinadora reproduza os mesmos resultados da CI;
- nenhuma cota ou custo de API seja consumido durante os testes.

Evidências do modo nos testes: `tests/unit/test_curation_service.py` (`test_offline_replay_adapter_curated_lists`, `test_offline_replay_adapter_search_places`, `test_cached_places_adapter_cache_aside_sqlite`, `test_create_places_adapter_factory`) e `tests/integration/test_curation_api.py` (`test_cache_persistence_and_offline_replay`, `test_suggested_curation_endpoint`, `test_places_search_autocomplete_endpoint`).

Além do Modo Offline Replay, `tests/integration/test_curation_api.py` usa uma fixture `autouse=True` (`isolated_places_adapter`) que instancia um banco SQLite temporário exclusivo por caso (`tmp_path / "places.db"`) e fecha a conexão no teardown, eliminando vazamento de estado entre testes e em execuções concorrentes (`test_places_cache_is_independent_between_cases`, `test_concurrent_places_caches_remain_isolated`).

---

## 5. Técnicas aplicadas

### 5.1 Particionamento em classes de equivalência

Técnica que divide o domínio de entrada em classes válidas e inválidas de comportamento equivalente, escolhendo um representante de cada classe para minimizar redundância mantendo cobertura.

**Exemplo Kairos — perfis de alimentação e Estimativa de Gastos (RF07).** `test_budget_calculation_varies_by_food_profile` em `tests/unit/test_dining_and_budget.py` particiona o parâmetro `food_profile` nas três classes do enum `FoodProfile` (`budget`, `moderate`, `fine_dining`), verificando que cada classe aplica a diária correspondente (`120.0`, `180.0`, `350.0` BRL/pessoa).

**Exemplo Kairos — categorias de Perfil de Preferência (RF04).** `test_all_six_preference_categories_modulate_utility` em `tests/unit/test_preferences_service.py` cobre as seis classes temáticas canônicas (Coffee, Wine, Museum, Nature, Gastronomy & Fine Dining, Street Food), verificando que cada categoria modula a Pontuação de Utilidade.

**Exemplo Kairos — URLs proibidas (RF05).** `test_import_link_ssrf_protection_returns_400` em `tests/integration/test_import_link_api.py` e `test_ssrf_validator_blocks_forbidden_urls` em `tests/unit/test_link_parser_service.py` agrupam em uma classe de equivalência os esquemas e hosts proibidos (`file://`, `ftp://`, loopback `127.0.0.1`/`localhost`, redes privadas `10.0.0.0/8`, `192.168.0.0/16`), esperando rejeição HTTP 400/validação negativa para todos os representantes.

**Exemplo Kairos — Modal de Transporte da Conexão Interurbana e alias legado (RF09/RF08).** Em `tests/unit/test_models.py` (16 casos), `test_intercityconnection_defaults_boarding_cutoff_per_modal` particiona o Modal de Transporte entre `flying` (Margem de Embarque padrão `120` min) e os modais terrestres/alternativos (`driving`, `transit` e fallback, com `30` min), aceitando membros de `TransportMode` ou texto. `test_intercityconnection_canonical_modal_wins_over_legacy_mode` confirma que o campo canônico `modal` prevalece sobre o alias legado `mode` sem duplicar estado em `__dict__`.

### 5.2 Análise de valor limite

Técnica que testa os valores nas fronteiras das classes de equivalência (mínimo, máximo, imediatamente abaixo/acima), onde defeitos de offset são mais prováveis.

**Exemplo Kairos — intensidade do Perfil de Preferência (RF04/RF03).** A escala canônica é 0–10, com gatilho de slot temático em `>= 5`. A fronteira 5 é o ponto crítico: `test_contextual_dining_slots_includes_thematic_slots_at_intensity_five` em `tests/integration/test_dining_api.py` verifica o disparo da Pausa para Café e do slot de Wine Bar exatamente no limite `5.0`. `test_preference_intensity_modulates_utility` em `tests/unit/test_preferences_service.py` complementa com o comportamento nos extremos `0.0` e `10.0` da escala.

**Exemplo Kairos — quantidade de POIs e variáveis geográficas (RF03/RF01).** Em `tests/property/test_optw_properties.py`, as estratégias `st.integers(min_value=1, max_value=8)` fixam o limite inferior (1 POI) e superior (8 POIs) do domínio gerado, enquanto `st.floats(min_value=-23.6, max_value=-23.5)` delimita as coordenadas da amostra de São Paulo. `test_budget_calculation_varies_by_travelers_count` em `tests/unit/test_dining_and_budget.py` parametriza `{1, 2, 4}` viajantes, cobrindo o mínimo e valores acima dele; `test_backup_validate_rejects_non_positive_travelers` em `tests/integration/test_trip_backup_api.py` verifica as fronteiras inválidas `{0, -1}` com rejeição HTTP 422.

**Exemplo Kairos — tamanho da Janela de Disponibilidade.** A asserção `itinerary.total_duration_minutes <= window.duration_minutes` em `test_optw_itinerary_never_exceeds_availability_window` (`tests/property/test_optw_properties.py`) verifica explicitamente o limite superior da janela (9h = 540 min), além dos limites de chegada (`>= start_time`) e partida (`<= end_time`).

### 5.3 Property-Based Testing (`hypothesis`)

Técnica que gera entradas arbitrárias e verifica invariantes que devem valer para **todas** elas, mais abrangente que exemplos pontuais para lógica temporal e de otimização.

**Exemplo Kairos — invariantes do solver OPTW (RF03/RF01).** `tests/property/test_optw_properties.py` contém dois casos formais:

- `test_optw_itinerary_never_exceeds_availability_window`: para quaisquer coordenadas de Ponto de Partida/Retorno e de 1 a 8 POIs, o Roteiro nunca excede a Janela de Disponibilidade e nenhuma visita a Ponto de Interesse (POI) fica fora dela.
- `test_optw_itinerary_never_collides_with_reserved_slots`: com combinações booleanas de café/vinho e Slots de Refeição reservados, prova que nenhuma visita a Ponto de Interesse (POI) sobrepõe um slot reservado — a invariante é expressa como `max(início_visita, início_slot) < min(fim_visita, fim_slot)` deve ser sempre falsa.

**Exemplo Kairos — monotonicidade do Perfil de Preferência (RF04).** `test_preference_monotonicity_property` em `tests/property/test_preferences_properties.py` estabelece que aumentar a intensidade de uma categoria nunca diminui a Pontuação de Utilidade correspondente.

**Exemplo Kairos — invariantes do Deslocamento em Cascata e round-trip (RF06/RF01/RF08).** `test_ripple_shift_invariants` e `test_trip_json_round_trip_idempotence` em `tests/property/test_ripple_shift_properties.py` provam, respectivamente, que estender uma Etapa de Viagem em $+N$ dias propaga exatamente $+N$ para etapas e Conexões Interurbanas subsequentes sem duplicar POIs, e que serializar/desserializar a Viagem preserva dias de transição e dados.

### 5.4 Teste de mutação (`mutmut`)

Técnica de avaliação da eficácia dos testes: `mutmut` aplica mutações no código de produção (troca de operadores, constantes, condicionais) e verifica se a suíte "mata" o mutante (falha). Mutantes sobreviventes indicam lacunas de asserção invisíveis à cobertura de linhas.

**Aplicação no Kairos.** Executado no modo `--full` do gate em workspace isolado sobre `src/core/` (com `KAIROS_MUTATION=1`, ativando o perfil `kairos_sem_prazo` em `tests/conftest.py` verificado por `tests/unit/test_hypothesis_profile.py`). Os alvos de maior valor são os pontos com asserções de invariante: `src/core/solvers/optw.py` (comparações de tempo, cálculo de janela, velocidade de Deslocamento por Modal Urbano, bloqueio de slots), `src/core/services/replanning.py` (intervalos desocupados de Slots de Refeição e teto interurbano) e `src/core/services/schedule.py` (cálculo de Deslocamento em Cascata). Cada mutante sobrevivente nestes módulos deve ser convertido em um novo caso de teste nas camadas unitária ou de propriedade descritas acima, fechando o ciclo red→green.

### 5.5 Contratos HTTP e de estrutura HTML (RF06/RF08)

Para os fluxos de Deslocamento em Cascata e Backup JSON, a verificação combina requisições `TestClient` (status 200/400/422, datas anteriores e recalculadas, rejeição de campos desconhecidos e escalares com tipo incompatível, normalização de strings ISO e idempotência da Viagem) com asserções sobre o HTML servido: presença do painel de planejamento, do Modal de Confirmação de Impacto e dos controles de Backup JSON; atributos estáveis (`data-action`, `data-endpoint`, `data-persist-trip`, `data-impact-field`, `data-role`); rótulos visíveis canônicos e o catálogo de mensagens exibidas no banner. Na refatoração arquitetural (#103/#118), o endpoint `POST /api/trip/backup/validate` passou a delegar diretamente para `validate_backup_payload` em `src/adapters/web/backup.py` (`Trip.model_validate(payload, strict=True)` + `collect_unknown_fields`), eliminando oito classes espelho de backup e validando os 13 casos de `tests/integration/test_trip_backup_api.py`. O teste de vocabulário (`tests/unit/test_index_html_vocabulary.py`) inspeciona rótulos e mensagens de `index.html` contra o `GLOSSARY.md`. A técnica observa contratos externos — sem depender de navegador real (ADR 0002); a lacuna parcial correspondente está em §8.

### 5.6 Eventos de Contingência e Replanejamento (RF10/RF11/RF12/RF13)

Técnica: classes de equivalência sobre os quatro tipos de Evento de Contingência (`delay`, `closure`, `skip`, `duration_adjustment` em `ContingencyEventRequest`), invariantes do Replanejamento, contratos HTTP de `POST /api/trip/replan` e execução offline da lógica JavaScript da timeline em `node:vm`:

- **Eventos e orquestração (RF10/RF13)**: Os Eventos de Domínio em `src/core/domain/events.py` são validados em `tests/unit/test_events.py` (10 casos); o mapeamento e a orquestração sequencial em `src/adapters/web/contingency.py` (`to_domain_event`, `apply_contingency_event`, `orchestrate_trip_replan`) são exercitados em `tests/unit/test_apply_contingency_event.py` (4 casos) e `tests/unit/test_adapters_web_app.py` (8 casos).
- **Motor e regras de Replanejamento pós-#104/#117 (RF11/RF12/RF13)**: `tests/unit/test_replanning_service.py` (14 casos) e `tests/integration/test_trip_replan_endpoint.py` (8 casos) verificam:
  - adoção de `POI.stay_duration_minutes` como Tempo de Permanência padrão na reotimização quando não há `DurationAdjustmentEvent` para o POI (`test_replan_uses_poi_stay_duration_when_no_adjustment_exists`);
  - bloqueio de Slots de Refeição futuros já reservados — inclusive sem estabelecimento selecionado — via `reserved_meal_slots` e `reserved_future_stops`, fatiando a Janela de Disponibilidade restante em subintervalos desocupados em `ReplanningService._free_windows` (`test_replan_does_not_overlap_future_reserved_meal_slot`, `test_replan_blocks_reserved_meal_slots_directly`, `test_future_meal_slot_blocks_replanned_visit_without_selected_place`);
  - preservação do histórico até `current_time`, aplicação do teto seguro da Conexão Interurbana e emissão de `InterCityRiskAlert` com déficit em minutos.
- **Comportamento JavaScript da timeline (RF03/RF08/RF12/RF13)**: `tests/integration/test_web_replan_behavior.py::test_browser_replanning_flow` executa `tests/integration/web_replan_behavior.cjs` via `node --test` + `node:vm`, validando três cenários extraídos diretamente de `src/adapters/web/templates/index.html`: (1) vinculação inicial da timeline a um `TripDay` existente; (2) envio de `reserved_meal_slots` e `reserved_future_stops` e persistência do Roteiro replanejado no `TripDay` original mesmo após mudança de data; (3) preservação da hora local do relógio pós-contingência em fuso não-UTC (`TZ=America/Sao_Paulo`).

A interação por cliques e manipulação visual dos controles em navegador real permanece registrada como lacuna parcial em §8.

### 5.7 Validação docs-as-code e gate de qualidade

Técnica: testes de CLI com documentos e árvore de código isolados por `tmp_path`, além de teste de integração do gate com ferramentas externas simuladas. `tests/unit/test_docs_as_code_validator.py` verifica que o validador aceita lacunas parciais de navegador e rejeita afirmações de ausência total quando os artefatos estão presentes; `tests/unit/test_traceability_matrix_generator.py` verifica geração/verificação da matriz a partir dos marcadores `requirement`; `tests/unit/test_quality_gate_validators.py` comprova que divergências propositais em marcadores, matriz e documentação derrubam o gate sem alterar o repositório; `tests/unit/test_quality_cli_shared_imports.py` cobre a importação compartilhada, a não mutação de `sys.path`/supressão de lint e a execução dos três CLIs como script e como módulo. O script `verify_quality.sh` automatiza `ruff`, `mypy --strict`, `radon cc -s src` (`< 10`), `pytest --cov` (`>= 85%`), os validadores de rastreabilidade (`validate_traceability.py` e `generate_traceability_matrix.py --check`) e o validador docs-as-code (`validate_docs_as_code.py`), com estágio opcional `--full` executando `mutmut` sobre `src/core/`, sendo executado como gate antes de commits e PRs.

### 5.8 Modal Urbano do Dia de Viagem (RF14)

Técnica: particionamento em classes de equivalência, análise de fronteira de viabilidade temporal e contratos HTTP/Strategy sobre o Modal Urbano no Dia de Viagem (`TripDay.urban_mode`) e na otimização do Roteiro (`POST /api/trip/optimize`).

- **Domínio e compatibilidade de backup (`tests/unit/test_domain_trip.py` e `tests/integration/test_trip_backup_api.py`, 5 casos)**:
  - Classes válidas: `walking` e `driving` (`UrbanMode` `StrEnum`), assumindo `driving` por omissão — inclusive em backups JSON legados sem `urban_mode` — e preservando modais distintos por Dia de Viagem na mesma Etapa de Viagem (`test_trip_day_urban_mode_defaults_to_driving_and_keeps_urban_values`, `test_legacy_trip_backup_without_urban_mode_loads_as_driving`, `test_trip_stage_preserves_distinct_urban_modes_across_days_in_round_trip`, `test_backup_validate_preserves_urban_mode_and_defaults_legacy_day`).
  - Classe inválida: modais de Conexão Interurbana (`flying` e `transit`) são rejeitados sem coerção para `driving` (`test_trip_day_rejects_flying_and_transit`, HTTP 422 em `test_backup_validate_preserves_urban_mode_and_defaults_legacy_day`).
- **Otimização e velocidades de Deslocamento (`tests/integration/test_optimize_api.py`, 5 casos)**:
  - Equivalência de padrão: omitir `urban_mode` em `POST /api/trip/optimize` produz exatamente o mesmo Deslocamento que `urban_mode: "driving"` (`25.0` km/h, `DEFAULT_URBAN_SPEED_KMH`), verificado em `test_optimize_omitted_and_driving_modal_have_same_25_kmh_displacement`.
  - Diferenciação de estratégia (`urban_mode_speed_kmh`): `urban_mode: "walking"` (`5.0` km/h) gera tempo de Deslocamento maior que `driving` (`test_optimize_walking_displacement_exceeds_driving`), descarta Ponto de Interesse (POI) que ultrapassa a fronteira da Janela de Disponibilidade preservando a viabilidade do Roteiro (`test_optimize_walking_drops_poi_that_no_longer_fits_the_window`) e continua bloqueando Slots de Refeição reservados (`test_optimize_walking_respects_reserved_slots`).
  - Rejeição estrita na API: `flying` e `transit` em `OptimizeRequest.urban_mode` retornam HTTP 422 (`test_optimize_rejects_flying_and_transit`).

---

## 6. Casos de teste — resumo por técnica

| ID do caso | Técnica | Requisito | Arquivo / função |
| --- | --- | --- | --- |
| CT-DOM-01 | Classes de equivalência | RF01 | `tests/unit/test_domain_trip.py::test_trip_stage_days_generation_with_base_hotel` |
| CT-DOM-02 | Valor limite / Dia de Troca de Hospedagem | RF02 | `tests/unit/test_domain_trip.py::test_trip_stage_custom_hotel_override_and_transition_detection` |
| CT-OPTW-01 | Property-Based | RF03 | `tests/property/test_optw_properties.py::test_optw_itinerary_never_exceeds_availability_window` |
| CT-OPTW-02 | Property-Based | RF03 | `tests/property/test_optw_properties.py::test_optw_itinerary_never_collides_with_reserved_slots` |
| CT-PREF-01 | Valor limite (`>= 5`) | RF03, RF04 | `tests/integration/test_dining_api.py::test_contextual_dining_slots_includes_thematic_slots_at_intensity_five` |
| CT-PREF-02 | Property-Based (monotonicidade) | RF04 | `tests/property/test_preferences_properties.py::test_preference_monotonicity_property` |
| CT-CUR-01 | Classes de equivalência | RF05 | `tests/integration/test_import_link_api.py::test_import_link_ssrf_protection_returns_400` |
| CT-CACHE-01 | Isolamento por caso / concorrência (`tmp_path`) | RF05 | `tests/integration/test_curation_api.py::test_places_cache_is_independent_between_cases`, `::test_concurrent_places_caches_remain_isolated`, `::test_cache_persistence_and_offline_replay` |
| CT-RIPPLE-01 | Invariante / Property-Based | RF06 | `tests/property/test_ripple_shift_properties.py::test_ripple_shift_invariants` |
| CT-RIPPLE-02 | Contrato HTTP (prévia, datas anteriores/recalculadas, deltas ±) | RF06 | `tests/integration/test_schedule_api.py::test_ripple_shift_preview_endpoint`, `::test_ripple_shift_preview_exposes_old_and_new_dates_for_negative_delta`, `::test_ripple_shift_apply_matches_preview_dates_for_positive_delta` |
| CT-RIPPLE-03 | Contrato HTTP (aplicação, persistência no servidor e rejeições) | RF06 | `tests/integration/test_schedule_api.py::test_ripple_shift_apply_endpoint`, `::test_ripple_shift_apply_rejects_unknown_stage_without_server_state`, `::test_ripple_shift_apply_rejects_shrink_that_eliminates_stage` |
| CT-RIPPLE-04 | Contrato HTML (prévia, modal, ações, persistência declarada, banner) | RF06 | `tests/integration/test_web_app.py::test_index_page_exposes_trip_planning_section`, `::test_index_page_exposes_impact_confirmation_modal`, `::test_index_page_declares_ripple_actions_and_persistence_intent`, `::test_index_page_declares_user_facing_error_messages` |
| CT-RIPPLE-05 | Contrato HTTP (corpo único de prévia/aplicação, identificação da Conexão e hora de partida) | RF06 | `tests/integration/test_schedule_api.py::test_ripple_shift_preview_and_apply_share_one_request_shape` |
| CT-BUD-01 | Classes de equivalência | RF07 | `tests/unit/test_dining_and_budget.py::test_budget_calculation_varies_by_food_profile` |
| CT-EXP-01 | Round-trip / serialização | RF08 | `tests/property/test_ripple_shift_properties.py::test_trip_json_round_trip_idempotence` |
| CT-BKP-01 | Contrato HTTP (`validate_backup_payload`: 200/422, campos desconhecidos, tipos estritos, strings ISO e idempotência) | RF08 | `tests/integration/test_trip_backup_api.py` (13 casos, incluindo `::test_backup_validate_returns_validated_trip_and_is_idempotent`, `::test_backup_validate_rejects_unknown_fields_and_untyped_numbers`, `::test_backup_validate_round_trips_itinerary_and_route_stops`, `::test_backup_validate_rejects_non_positive_travelers`) |
| CT-BKP-02 | Contrato HTML (exportar/restaurar, endpoint, mensagens no banner) | RF08 | `tests/integration/test_web_app.py::test_index_page_exposes_json_backup_controls`, `::test_backup_restore_controls_declare_picker_and_change_trigger`, `::test_backup_restore_success_contract_uses_validated_trip_and_render_targets`, `::test_backup_restore_failure_contract_keeps_trip_and_reports_in_banner`, `::test_index_page_declares_user_facing_error_messages` |
| CT-VOC-01 | Estrutura / vocabulário canônico | RF06, RF08 | `tests/unit/test_index_html_vocabulary.py::test_index_html_new_flow_sections_use_canonical_vocabulary`, `::test_index_html_new_flow_scripts_use_canonical_vocabulary`, `::test_index_html_card_title_uses_canonical_vocabulary` |
| CT-MOD-01 | Classes de equivalência / compatibilidade `modal` e `mode` | RF09 | `tests/unit/test_models.py` (16 casos, incluindo `::test_intercityconnection_canonical_modal_wins_over_legacy_mode`, `::test_intercityconnection_defaults_boarding_cutoff_per_modal`), `tests/integration/test_trip_backup_api.py::test_legacy_mode_only_preserves_intercity_modal_and_boarding_margin`, `::test_backup_validate_rejects_unknown_field_in_legacy_connection`, `tests/unit/test_schedule_service.py` |
| CT-CONT-01 | Classes de equivalência / contrato HTTP | RF10, RF13 | `tests/unit/test_events.py`, `tests/unit/test_apply_contingency_event.py`, `tests/unit/test_adapters_web_app.py` |
| CT-REPL-01 | Invariante / contrato HTTP / Tempo de Permanência padrão e Slots de Refeição | RF03, RF11, RF12, RF13 | `tests/unit/test_replanning_service.py` (`::test_replan_uses_poi_stay_duration_when_no_adjustment_exists`, `::test_replan_blocks_reserved_meal_slots_directly`, `::test_replan_does_not_overlap_future_reserved_meal_slot`), `tests/integration/test_trip_replan_endpoint.py` (`::test_future_meal_slot_blocks_replanned_visit_without_selected_place`) |
| CT-REPL-02 | Execução offline JS (`node --test` + `node:vm`) e fuso não-UTC | RF03, RF08, RF12, RF13 | `tests/integration/test_web_replan_behavior.py::test_browser_replanning_flow` -> `tests/integration/web_replan_behavior.cjs` (3 casos) |
| CT-URB-01 | Classes de equivalência / round-trip (`TripDay.urban_mode` e backup legado) | RF14 | `tests/unit/test_domain_trip.py::test_trip_day_urban_mode_defaults_to_driving_and_keeps_urban_values`, `::test_trip_day_rejects_flying_and_transit`, `::test_legacy_trip_backup_without_urban_mode_loads_as_driving`, `::test_trip_stage_preserves_distinct_urban_modes_across_days_in_round_trip`, `tests/integration/test_trip_backup_api.py::test_backup_validate_preserves_urban_mode_and_defaults_legacy_day` |
| CT-URB-02 | Contrato HTTP / Estratégia de velocidade (`25` vs `5` km/h) | RF14 | `tests/integration/test_optimize_api.py::test_optimize_omitted_and_driving_modal_have_same_25_kmh_displacement`, `::test_optimize_walking_displacement_exceeds_driving`, `::test_optimize_rejects_flying_and_transit` |
| CT-URB-03 | Análise de fronteira / bloqueio de Slots de Refeição em `walking` | RF14 | `tests/integration/test_optimize_api.py::test_optimize_walking_drops_poi_that_no_longer_fits_the_window`, `::test_optimize_walking_respects_reserved_slots` |
| CT-QUAL-01 | Docs-as-code / matriz / gate | Qualidade | `tests/unit/test_docs_as_code_validator.py`, `tests/unit/test_traceability_matrix_generator.py`, `tests/unit/test_quality_gate_validators.py`, `tests/unit/test_quality_cli_shared_imports.py`, `verify_quality.sh` |

---

## 7. Matriz de Rastreabilidade RF01–RF14 × testes

Cada requisito é ligado a arquivos e casos de teste **existentes** no worktree. Caminhos em `tests/` e `src/` foram verificados quanto à existência.
A tabela principal abaixo (RF01–RF08) é gerada e verificada automaticamente por `python scripts/generate_traceability_matrix.py --plan docs/testing/test-plan-29119.md --spec docs/especificacao-requisitos-funcionais.md --root .` (equivalente a `python -m scripts.generate_traceability_matrix` com os mesmos argumentos); o gerador reutiliza a coleta de marcadores de `scripts/quality_cli_common.py` e o gate rápido executa essa verificação com `--check`, sem gravar. Os requisitos suplementares RF09–RF14 são detalhados em §7.1 e têm seus marcadores validados contra a especificação por `scripts/validate_traceability.py`.

| RF | Requisito | Testes unitários | Testes de integração | Testes de propriedade | Código de produção relacionado |
| --- | --- | --- | --- | --- | --- |
| **RF01** | Decomposição em Dias de Viagem e Hospedagem Dinâmica | `tests/unit/test_domain_trip.py` — `test_accommodation_creation_and_coordinates`, `test_deserialized_trip_relinks_previous_day_accommodations_for_transition_detection`, `test_trip_stage_custom_hotel_override_and_transition_detection`, `test_trip_stage_days_generation_with_base_hotel`; `tests/unit/test_optw_solver.py` — `test_optw_solver_respects_time_budget_and_depots` | — | `tests/property/test_ripple_shift_properties.py` — `test_ripple_shift_invariants`, `test_trip_json_round_trip_idempotence` | `src/core/domain/models.py` |

### 7.1 Extensões RF09–RF14

Os requisitos RF09–RF14 ampliam o modelo de Conexão Interurbana, o motor OPTW, os Eventos de Contingência, o Replanejamento e o Modal Urbano do Dia de Viagem. Marcadores `@pytest.mark.requirement` desses IDs são aceitos pelo validador offline e permanecem preservados fora do bloco automático RF01–RF08 de `generate_traceability_matrix.py`.

| RF | Requisito | Testes unitários | Testes de integração | Testes de propriedade / contratos | Código de produção relacionado |
| --- | --- | --- | --- | --- | --- |
| **RF09** | Conexão Interurbana: Departure Datetime e Margem de Embarque | `tests/unit/test_models.py` — `test_intercityconnection_canonical_modal_wins_over_legacy_mode` (+ 15 casos contratuais de `departure_datetime`, `boarding_cutoff_minutes` e alias legado `mode`); `tests/unit/test_schedule_service.py` (validação de Janela de Funcionamento e Janela de Disponibilidade) | `tests/integration/test_trip_backup_api.py` — `test_backup_validate_rejects_unknown_field_in_legacy_connection`, `test_legacy_mode_only_preserves_intercity_modal_and_boarding_margin` | `tests/test_ticket_34_spec.py` (7 casos contratuais) | `src/core/domain/models.py` (`InterCityConnection`, `TransportMode`), `src/core/services/schedule.py` (`ScheduleService`) |
| **RF10** | Eventos de Contingência Tipados (`ContingencyEventRequest`) | Cobertura contratual sem marcador `@pytest.mark.requirement("RF10")`: `tests/unit/test_events.py` (10 casos), `tests/unit/test_apply_contingency_event.py` (4 casos), `tests/unit/test_adapters_web_app.py` (8 casos de `to_domain_event` / `orchestrate_trip_replan`) | `tests/integration/test_trip_replan_endpoint.py` (requisições tipadas `delay`, `closure`, `skip` e `duration_adjustment` em `POST /api/trip/replan`) | — | `src/core/domain/events.py`, `src/adapters/web/app.py` (`ContingencyEventRequest`), `src/adapters/web/contingency.py` |
| **RF11** | Motor OPTW (#36) | `tests/unit/test_replanning_service.py` — `test_replan_uses_poi_stay_duration_when_no_adjustment_exists`; cobertura contratual adicional em `tests/unit/test_optw_solver.py` (12 casos de inserção gulosa, busca local 2-opt/swap e `POI.stay_duration_minutes`) | `tests/integration/test_optimize_api.py` (`POST /api/trip/optimize`) | `tests/property/test_optw_properties.py` (invariantes de janela e slots reservados) | `src/core/solvers/optw.py` (`OPTWSolver`, `FeasibilityContext`, `CandidateSchedule`) |
| **RF12** | Replanejamento Dinâmico do Dia de Viagem (#37) | `tests/unit/test_replanning_service.py` — `test_replan_blocks_reserved_meal_slots_directly`, `test_replan_does_not_overlap_future_reserved_meal_slot`, `test_replan_uses_poi_stay_duration_when_no_adjustment_exists` (+ 9 casos contratuais de histórico, janelas desocupadas, teto interurbano e alerta de risco) | `tests/integration/test_trip_replan_endpoint.py` — `test_future_meal_slot_blocks_replanned_visit_without_selected_place`; `tests/integration/test_web_replan_behavior.py` — `test_browser_replanning_flow` (`tests/integration/web_replan_behavior.cjs`) | `tests/unit/test_replanning_service.py` (`test_propriedade_nenhuma_parada_passada_alterada`, `test_propriedade_janelas_de_funcionamento_e_disponibilidade_nao_violadas`) | `src/core/services/replanning.py` (`ReplanningService`, `ReplanResult`, `InterCityRiskAlert`) |
| **RF13** | Endpoint `POST /api/trip/replan` e Controles de Contingência na Timeline (#38) | `tests/unit/test_adapters_web_app.py` (`test_orchestrate_trip_replan_applies_events_in_sequence`, `test_to_domain_event_receives_accumulated_current_time`, `test_to_domain_event_maps_closure_skip_and_duration_adjustment`) | `tests/integration/test_trip_replan_endpoint.py` — `test_future_meal_slot_blocks_replanned_visit_without_selected_place` (+ 7 casos de contingência, `duration_adjustment`, `reserved_future_stops` e `intercity_risk_alert`); `tests/integration/test_web_replan_behavior.py` — `test_browser_replanning_flow` (`web_replan_behavior.cjs`); `tests/integration/test_web_app.py` (`test_index_page_keeps_day_contingency_controls`) | — | `src/adapters/web/app.py` (`POST /api/trip/replan`), `src/adapters/web/contingency.py`, `src/adapters/web/templates/index.html` — interação visual em navegador real não automatizada (§8) |
| **RF14** | Modal Urbano do Dia de Viagem no Deslocamento do Roteiro | `tests/unit/test_domain_trip.py` — `test_legacy_trip_backup_without_urban_mode_loads_as_driving`, `test_trip_day_rejects_flying_and_transit`, `test_trip_day_urban_mode_defaults_to_driving_and_keeps_urban_values`, `test_trip_stage_preserves_distinct_urban_modes_across_days_in_round_trip` | `tests/integration/test_optimize_api.py` — `test_optimize_omitted_and_driving_modal_have_same_25_kmh_displacement`, `test_optimize_rejects_flying_and_transit`, `test_optimize_walking_displacement_exceeds_driving`, `test_optimize_walking_drops_poi_that_no_longer_fits_the_window`, `test_optimize_walking_respects_reserved_slots`; `tests/integration/test_trip_backup_api.py` — `test_backup_validate_preserves_urban_mode_and_defaults_legacy_day` | — | `src/core/domain/models.py` (`UrbanMode`, `TripDay.urban_mode`), `src/core/solvers/optw.py` (`urban_mode_speed_kmh`, `_URBAN_MODE_SPEED_KMH`, `DEFAULT_URBAN_SPEED_KMH`), `src/adapters/web/app.py` (`OptimizeRequest.urban_mode`), `src/adapters/web/backup.py` |

---

## 8. Lacunas conhecidas

Registro honesto do que **ainda não** possui cobertura automatizada. Os itens 1–3 são **lacunas parciais**: os contratos HTTP, a estrutura HTML e o runtime JavaScript do Replanejamento estão implementados e testados (§5.6, §7), permanecendo sem automação apenas a interação em navegador real (ADR 0002); não devem ser lidos como ausência de código ou de testes. Os itens 4–5 registram limitações de fidelidade da suíte; a antiga lacuna de isolamento do cache SQLite nos testes de integração foi resolvida em #104/#117 via `isolated_places_adapter` (`tmp_path` por caso) e validada contra concorrência (§4, §9).

1. **Interação em navegador real — Backup/restauração JSON (RF08, lacuna parcial)**: o contrato HTTP de `POST /api/trip/backup/validate` (`src/adapters/web/backup.py::validate_backup_payload`) cobre respostas 200 (Viagem normalizada) e 422 (schema inválido), a idempotência (`test_backup_validate_returns_validated_trip_and_is_idempotent`), o round-trip (`test_trip_json_round_trip_idempotence`) e a compatibilidade com `TripDay.urban_mode` e `InterCityConnection.modal`; a estrutura HTML cobre os botões *Exportar Backup JSON* / *Restaurar Backup JSON*, o seletor de arquivo, o endpoint chamado e o banner para arquivo não-JSON ou incompatível (`tests/integration/test_web_app.py`). Restam sem automação apenas o download do `.json`, a escolha de arquivo no seletor nativo e a observação do `localStorage` em navegador real — nenhuma automação E2E é introduzida, conforme ADR 0002.
2. **Interação em navegador real — Modal de Confirmação de Impacto (RF06, lacuna parcial)**: os contratos HTTP de `preview`/`apply` (inclusive datas anteriores e recalculadas, rejeições e persistência no servidor) e as invariantes de propagação são testados; o modal existe em `src/adapters/web/templates/index.html` e seus contratos estruturais são verificados em `tests/integration/test_web_app.py` (datas anteriores/recalculadas, horário de partida, ações, endpoints, intenção de persistência e banner de erro). Não há automação E2E para abrir o modal por clique, avaliar layout/visibilidade, observar escritas no `localStorage` ou conferir a Viagem reatualizada após a confirmação (ADR 0002).
3. **Interação em navegador real — Eventos de Contingência e Replanejamento (RF10/RF12/RF13, lacuna parcial)**: há implementação e testes unitários/de integração (§7), complementados por `tests/integration/web_replan_behavior.cjs` (`node --test` + `node:vm`) que exercita a vinculação da timeline ao `TripDay`, o envio de `reserved_meal_slots`/`reserved_future_stops`, a preservação do fuso local e a gravação no `TripDay` original sob `kairos_trip_state_v1`. Permanece sem automação apenas a manipulação visual por cliques dos controles na timeline em navegador real (ADR 0002).
4. **Matriz de Deslocamento aproximada por haversine**: os tempos e distâncias de Deslocamento entre Pontos de Interesse (POI) usam aproximação ortodrômica por haversine (`25.0` km/h em `driving` e `5.0` km/h em `walking`), não a API de rotas do Google Maps em todos os cenários. Testes de propriedade validam invariantes temporais, mas não a fidelidade viária da Matriz de Deslocamento.
5. **Teste SSRF com DNS real**: a proteção SSRF é testada com URLs proibidas e com simulação de DNS rebinding/ip-pinning (`test_dns_rebinding_simulation_dual_homed_host_is_rejected`, `test_dns_rebinding_ip_pinning_transport_connects_only_to_validated_ip`). Não há teste de integração que resolva um hostname com DNS real; a garantia contra rebinding depende da simulação.

---

## 9. Riscos

| Risco | Impacto | Mitigação |
| --- | --- | --- |
| Instabilidade de entradas geradas por `hypothesis` (floats/coordenadas extremos) produzindo falsos negativos | Médio | Restringir estratégias a domínios geográficos válidos (São Paulo/Lima) e fixar sementes quando necessário; manter `KAIROS_MUTATION=1` isolado no perfil `kairos_sem_prazo`. |
| Mutantes sobreviventes em `src/core/` não detectados pelas camadas atuais | Alto | Executar `mutmut` no modo `--full` e converter cada sobrevivente em novo caso de teste (§5.4). |
| Regressão de isolamento do cache SQLite em novos testes de integração | Baixo | Manter a fixture `autouse=True` `isolated_places_adapter` (`tmp_path` por caso com fechamento explícito de `_conn`) em `tests/integration/test_curation_api.py` e a cobertura concorrente em `test_concurrent_places_caches_remain_isolated` (§4); exigir `cache_path` explícito caso novos arquivos exercitem `CachedPlacesAdapter`. |
| Falsa sensação de cobertura de SSRF sem DNS real | Alto | Manter explícita a limitação da simulação de DNS rebinding (lacuna §8.5) e revisar mudanças no validador e em `PinnedIPTransport` com atenção. |
| Lacunas parciais de interação em navegador real (Modal de Confirmação de Impacto do Deslocamento em Cascata, Eventos de Contingência/Replanejamento, Backup/restauração JSON) | Médio | Manter os contratos HTTP, os testes de estrutura HTML e `tests/integration/web_replan_behavior.cjs` (`node:vm`) registrados na matriz (§7) com limitações explícitas em §8; não introduzir automação E2E, conforme ADR 0002. |
| Deriva entre o JavaScript client-side da timeline e os contratos de Replanejamento/Backup | Médio | Executar `tests/integration/web_replan_behavior.cjs` no `pytest` (`test_web_replan_behavior.py`) com validação de fusos não-UTC (`TZ=America/Sao_Paulo`) e contratos de `reserved_meal_slots` / `reserved_future_stops`. |
| Dependência involuntária de credenciais/rede | Médio | Garantir `GOOGLE_MAPS_API_KEY` ausente na CI e uso do Modo Offline Replay com `catalog.json` (§4, ADR 0005). |
| Deriva de vocabulário em rótulos visíveis e nomes de casos de teste | Baixo | Manter `tests/unit/test_index_html_vocabulary.py` cobrindo os fluxos de Deslocamento em Cascata, Backup JSON e Modal Urbano, revisando termos contra o `GLOSSARY.md` antes do merge. |

---

## 10. Referências

- ISO/IEC/IEEE 29119-2:2013 — Software and systems engineering — Software testing — Part 2: Test processes.
- ISO/IEC/IEEE 29119-3:2013 — Part 3: Test documentation.
- ISO/IEC 25010:2011 — Systems and software quality models.
- ISO/IEC 5055:2021 — Information technology — Automated source code quality measures.
- [Especificação de Requisitos Funcionais](../especificacao-requisitos-funcionais.md), [GLOSSARY.md](../../GLOSSARY.md) e [ADRs 0001–0007](../adr/0001-formulacao-algoritmica-optw.md) deste repositório.
