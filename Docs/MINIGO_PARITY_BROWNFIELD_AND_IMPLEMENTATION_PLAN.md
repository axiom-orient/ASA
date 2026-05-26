# ASA-Minigo Core Parity Brownfield Pack And Implementation Plan

## 0. 입력 식별

- [FACT] 입력 파일명: 저장소 스냅샷 디렉토리 `minigo_core`, 작업 저장소 `ASA`
- [FACT] 루트 디렉토리:
  - `/Users/axient/repoAgent/minigo_core`
  - `/Users/axient/repoAgent/agents/ASA`
- [FACT] 분석 범위: 두 저장소 전체 파일 인벤토리 기준 전수 스캔
- [FACT] 인벤토리 명령:
  - `python3 /Users/axient/.codex/skills/analyze-repo-brownfield/scripts/repo_inventory.py /Users/axient/repoAgent/minigo_core`
  - `python3 /Users/axient/.codex/skills/analyze-repo-brownfield/scripts/repo_inventory.py /Users/axient/repoAgent/agents/ASA`

## 1. minigo_core Brownfield Pack

### REPO_OVERVIEW

- [FACT] 저장소 목적은 로컬 단일 에이전트 task loop 런타임이다. CLI 엔트리포인트는 [cmd/minigo-core/main.go](/Users/axient/repoAgent/minigo_core/cmd/minigo-core/main.go:1), 런타임 서비스 조립은 [coreagent/service.go](/Users/axient/repoAgent/minigo_core/coreagent/service.go:1), 상태기계 서비스는 [application/taskapp/service.go](/Users/axient/repoAgent/minigo_core/application/taskapp/service.go:1)에 있다.
- [FACT] 기술 스택은 Go 1.23, 표준 라이브러리 중심, JSONL 저널/스냅샷, OpenAI-compatible responses adapter, Claude-style skill/plugin parser다. 근거는 [go.mod](/Users/axient/repoAgent/minigo_core/go.mod:1), `runtime/*`, `adapters/executor/openairesponses/*`, `packs/skills/*`.
- [FACT] 주요 실행 단위는 `cmd/minigo-core`, durable runner, skill/plugin loading, tool hooks, web tools, verification이다.
- [INFERENCE] README 설명은 대체로 코드와 맞지만, 저장소 현재 상태는 `.dtm-runs`, `.DS_Store` 때문에 repo hygiene 테스트가 실패한다. 근거는 [repo_hygiene_test.go](/Users/axient/repoAgent/minigo_core/repo_hygiene_test.go:11)와 실제 `go test ./...` 결과.

### FILE_INVENTORY

- [FACT] 총 파일 수: 267
- [FACT] 분류 수:
  - `source`: 220
  - `test`: 69
  - `config/build/script`: 29
  - `docs/spec`: 19
  - `asset/generated/vendor/binary`: 1
  - `runtime/artifact/cache`: 0
- [FACT] 핵심 파일:
  - [cmd/minigo-core/main.go](/Users/axient/repoAgent/minigo_core/cmd/minigo-core/main.go:1)
    - 분류: `source`
    - 역할: CLI 엔트리포인트
    - 핵심 심볼: `main`
    - 연결: `adapters/corecli`
    - 중요한 로직: `corecli.Run`로 전체 제어 이양
  - [adapters/corecli/run.go](/Users/axient/repoAgent/minigo_core/adapters/corecli/run.go:1)
    - 분류: `source`
    - 역할: CLI orchestration
    - 핵심 심볼: `Run`
    - 연결: `options.go`, `skills.go`, `hooks.go`, `coreagent`
    - 중요한 로직: 옵션 파싱, skill loading, hook wiring, service 실행
  - [application/taskapp/service.go](/Users/axient/repoAgent/minigo_core/application/taskapp/service.go:1)
    - 분류: `source`
    - 역할: application service
    - 핵심 심볼: `Service`, `New`, `Run`, `Load`
    - 연결: `runtime/runner`, `taskverify`, `context_compiler`, interpreter
    - 중요한 로직: 저널/이펙트 저장소 조립, prompt compiler, interpreter, runner 구성
  - [runtime/runner/lifecycle.go](/Users/axient/repoAgent/minigo_core/runtime/runner/lifecycle.go:1)
    - 분류: `source`
    - 역할: durable message loop
    - 핵심 심볼: `TaskRunner`, `Run`, `Load`, `Resume`
    - 연결: `journal.go`, `effects.go`, `extensions/task`
    - 중요한 로직: snapshot 복구, queue drain, transition limit, 명령 실행/재생성
  - [packs/skills/api.go](/Users/axient/repoAgent/minigo_core/packs/skills/api.go:1)
    - 분류: `source`
    - 역할: skill loading API
    - 핵심 심볼: `LoadSelected`, `ListAvailable`, `Skill`, `PluginRoot`
    - 연결: `plugin.go`, `render.go`, `frontmatter.go`
    - 중요한 로직: local skill, command, plugin namespace, direct selector normalization
  - [packs/skills/plugin.go](/Users/axient/repoAgent/minigo_core/packs/skills/plugin.go:1)
    - 분류: `source`
    - 역할: plugin manifest 해석
    - 핵심 심볼: `pluginManifest`, `buildPluginSpec`, `loadPluginSkill`
    - 연결: `pluginpath`, `api.go`
    - 중요한 로직: `.claude-plugin/plugin.json`의 `name`, `skills`, `commands` 처리, root escape 방지
  - [extensions/shellskill/apply.go](/Users/axient/repoAgent/minigo_core/extensions/shellskill/apply.go:1)
    - 분류: `source`
    - 역할: opt-in shell skill 전처리
    - 핵심 심볼: `Apply`
    - 연결: `hooks.go`
    - 중요한 로직: inline/fenced shell 실행, session/prompt hook 결과를 prompt context로 주입
- [FACT] 비핵심 파일은 `packs/*`, `adapters/*`, `scripts/*`, fixture/testdata로 넓게 퍼져 있지만, 대부분 core runtime 또는 compatibility fixture를 보호하는 단위 테스트와 보조 utility다.

### MODULE_MAP

- [FACT] 모듈 구조는 계층 혼합형이다.
  - `core/`, `extensions/`, `ports/`, `packs/`: 순수 타입/상태기계/utility
  - `application/taskapp`: orchestration
  - `runtime/*`: persistence/replay/effects
  - `adapters/*`: provider, web, hooks, CLI
- [FACT] 엔트리포인트 경로는 `cmd -> adapters/corecli -> coreagent -> application/taskapp -> runtime/runner -> extensions/task machine` 순서다.
- [INFERENCE] `application/taskapp`가 제어권을 가장 많이 가지는 orchestration 중심이다.
- [FACT] 구조 guard는 [architecture_test.go](/Users/axient/repoAgent/minigo_core/architecture_test.go:13), [structure_test.go](/Users/axient/repoAgent/minigo_core/structure_test.go:10), [variant_boundary_test.go](/Users/axient/repoAgent/minigo_core/variant_boundary_test.go:9)가 보호한다.

### RUNTIME_FLOW

- [FACT] 시작점: `cmd/minigo-core/main.go` -> `corecli.Run`
- [FACT] 입력 수집: CLI flags, task text, selected skills, provider flags, hook flags
- [FACT] 처리 단계:
  1. 옵션 파싱
  2. skill/plugin selection 및 optional shell preprocessor
  3. service/runner/hook/provider wiring
  4. `StartRun` 이벤트 기록
  5. plan model call
  6. action loop
  7. verification
  8. final result render
- [FACT] 상태 변화는 `extensions/task/machine.go`의 `State`와 메시지/명령 변환으로 결정된다.
- [FACT] 외부 IO 경계는 파일, evidence, web, model executor, journal, effects, hook transports다.
- [FACT] 실패 경로는 action validation, effect retry exhaustion, hook block, verification failure, wait timeout이다.

### DEPENDENCY_MAP

- [FACT] 내부 집중 지점:
  - `application/taskapp`
  - `runtime/runner`
  - `packs/skills`
  - `adapters/corecli`
- [FACT] 외부 라이브러리 의존성은 거의 없고 표준 라이브러리 중심이다.
- [INFERENCE] 결합 hotspot은 `application/taskapp`와 `adapters/corecli`이며, CLI 옵션과 runtime capability가 강하게 연결된다.

### CORE_ABSTRACTIONS

- [FACT] 핵심 추상화:
  - `task.State`, `task.Message`, `task.Command`
  - `TaskRunner`
  - `PromptCompiler`
  - `Skill`
  - `ToolHookPort`
- [FACT] 이 추상화가 무너지면 프로젝트 정체성인 durable task loop, safe action loop, explicit skill context가 사라진다.
- [INFERENCE] `packs/skills`와 `extensions/shellskill`는 porting 시 가장 쉽게 분기되지만, `extensions/task`와 `runtime/runner`는 가장 고정된 코어다.

### RISKS_AND_GAPS

- [FACT] 구조 리스크: CLI와 orchestration 로직이 `adapters/corecli`에 상대적으로 많이 집중돼 있다.
- [FACT] 테스트 갭: 코드상 installed real Claude plugin과의 완전한 실환경 호환성은 fixture 중심으로만 입증된다.
- [FACT] 문서 불일치: README는 hygienic repo를 전제하지만 실제 repo는 hygiene 테스트 실패 상태다.
- [UNKNOWN] 실제 Claude 설치 플러그인 전체와의 호환 범위는 코드만으로 확정 불가

### REVERSE_ENGINEERING_SUMMARY

- [FACT] 한 줄 정체성: 작은 엔지니어링 작업용 durable single-agent local runtime
- [FACT] 가장 중요한 엔트리포인트: [adapters/corecli/run.go](/Users/axient/repoAgent/minigo_core/adapters/corecli/run.go:1)
- [FACT] 가장 중요한 런타임 흐름: `StartRun -> plan -> act loop -> verification -> result`
- [FACT] 가장 큰 구조 리스크: skill/plugin/hook compatibility가 여러 계층으로 분산돼 있음

## 2. ASA Brownfield Pack

### REPO_OVERVIEW

- [FACT] 저장소 목적은 Swift 패키지/CLI 형태의 local agent runtime + external providers-soa provider surface다. 근거는 [README.md](/Users/axient/repoAgent/agents/ASA/README.md:1), [Package.swift](/Users/axient/repoAgent/agents/ASA/Package.swift:1), [Sources/ASACommand/ASACommandMain.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASACommand/ASACommandMain.swift:1).
- [FACT] 기술 스택은 Swift 6, macOS 14+, SwiftPM, external `providers-soa` `soaKit` 기반 provider client, 자체 state machine/journal/effect store다.
- [FACT] 주요 실행 단위:
  - `asa run`
  - `asa send`
  - `asa models list`
  - `asa auth status|refresh`
- [FACT] 문서와 코드 정합성은 대체로 맞고, 현재 `swift test`와 `swift run asa run ...`가 실제로 성공한다.

### FILE_INVENTORY

- [FACT] 현재 릴리스 준비 기준 파일 수: `.build`, `.swiftpm`, `.DS_Store` 제외 70개
- [FACT] 현재 주요 분류 수:
  - Swift source: 41
  - Swift test: 14
  - Markdown docs: 12
- [FACT] 생성물/산출물:
  - `.build/**`: SwiftPM 빌드 아티팩트이며 릴리스 소스에 포함하지 않는다.
  - `Verification/*`: 현재는 재현 명령 문서만 유지하고, 릴리스 창의 로그는 필요 시 재생성한다.
- [FACT] 핵심 파일:
  - [Sources/ASACommand/ASACommandMain.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASACommand/ASACommandMain.swift:1)
    - 역할: CLI entrypoint와 runtime/provider route 분기
  - [Sources/ASAApplication/CoreService.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASAApplication/CoreService.swift:1)
    - 역할: actor 기반 durable runner
  - [Sources/ASACore/TaskReducer.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASACore/TaskReducer.swift:1)
    - 역할: 상태기계 reducer
  - [Sources/ASAApplication/CommandInterpreter.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASAApplication/CommandInterpreter.swift:1)
    - 역할: command -> event dispatch
  - [Sources/ASAAdapters/SkillPromptLoader.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASAAdapters/SkillPromptLoader.swift:1)
    - 역할: prompt-only skill loading
  - [Sources/ASAAdapters/PluginHookAdapters.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASAAdapters/PluginHookAdapters.swift:1)
    - 역할: command/http/model tool hooks
  - [Sources/ASAAdapters/ASASoaModelPort.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASAAdapters/ASASoaModelPort.swift:1)
    - 역할: provider adapter
  - [Sources/ASARuntime/JournalStore.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASARuntime/JournalStore.swift:1)
    - 역할: JSONL journal + snapshot
  - [Sources/ASARuntime/EffectStore.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASARuntime/EffectStore.swift:1)
    - 역할: effect ledger

### MODULE_MAP

- [FACT] 모듈 구조는 더 명시적인 Swift package 타깃 분리다.
  - `ASACore`: 순수 상태/계약
  - `ASARuntime`: persistence
  - `ASAApplication`: orchestration
  - `ASAAdapters`: filesystem/evidence/provider/web/skills/hooks
  - `ASACommand`: CLI composition
  - external `soaKit`, `ASASoaCLIKit`: provider surface
- [INFERENCE] minigo보다 레이어 이름은 더 깔끔하지만, minigo의 skill/plugin compatibility breadth는 아직 덜 이식됐다.

### RUNTIME_FLOW

- [FACT] 시작점: `ASACommand.main`
- [FACT] 입력 수집: global provider options + `run` subcommand options
- [FACT] 처리 단계:
  1. route parse
  2. provider or runtime path 선택
  3. runtime ports 구성
  4. `CoreService.run`
  5. reducer + command interpreter loop
  6. verification + rendering
- [FACT] `CoreService`는 저널 replay가 이미 있는 경우 바로 `load`처럼 반환한다.
- [FACT] tool hook block은 `beforeToolUse`에서 실행 전에 실패 이벤트로 변환된다.

### DEPENDENCY_MAP

- [FACT] 내부 dependency hotspot:
  - `ASACommand`
  - `ASAApplication/CoreService`
  - `ASAAdapters/SkillPromptLoader`
  - `ASAAdapters/PluginHookAdapters`
- [FACT] 외부 framework 목적:
  - Foundation / Dispatch: IO, regex, process, URLSession
  - SwiftPM: package modularization

### CORE_ABSTRACTIONS

- [FACT] 핵심 추상화:
  - `TaskState`, `TaskEvent`, `TaskCommand`
  - `Task*Port` protocols
  - `CoreService`
  - `PromptCompiler`
  - `Verification`
- [INFERENCE] 이 구조는 minigo의 `task.State`, `TaskRunner`, `PromptCompiler`를 Swift actor/enum/protocol 스타일로 옮긴 형태다.

### RISKS_AND_GAPS

- [FACT] 남은 기능 갭은 minigo/Claude 호환성의 완전성 검증 범위다.
- [FACT] 현재 ASA는 prompt-only skill loading, plugin manifest custom skill/command paths, direct invocation, opt-in shell extension, tool hooks, and skill inventory를 지원한다.
- [FACT] `.build`와 재생성 가능한 `Verification/*` 산출물은 brownfield 문서에서 생성물로 분리 표기해야 한다.
- [UNKNOWN] 현재 `/Users/axient/repoAgent/agents/ASA` 디렉터리는 Git 저장소 루트가 아니므로 GitHub remote, branch, staged files, tag 상태는 이 경로에서 검증할 수 없다.
- [UNKNOWN] 실제 Claude plugin 마켓플레이스 폴더와의 완전 호환성은 코드상 확인 불가

### REVERSE_ENGINEERING_SUMMARY

- [FACT] 한 줄 정체성: Swift로 재구성한 durable single-agent runtime + Soa-backed provider CLI
- [FACT] 가장 중요한 엔트리포인트: [Sources/ASACommand/ASACommandMain.swift](/Users/axient/repoAgent/agents/ASA/Sources/ASACommand/ASACommandMain.swift:1)
- [FACT] 가장 중요한 런타임 흐름: `run -> CoreService -> reducer loop -> verification`
- [FACT] 가장 큰 구조 리스크: provider/live behavior, GitHub source metadata, plugin 호환성은 일부 release 환경과 외부 파일 구조에 의존함

## 3. 기능 동등성 매트릭스

| 영역 | minigo_core | ASA 현재 | 목표 |
| --- | --- | --- | --- |
| runtime | [FACT] 완료 | [FACT] 거의 동일 | [FACT] 유지 |
| journal/effects | [FACT] 완료 | [FACT] 완료 | [FACT] parity hardening |
| verification | [FACT] 완료 | [FACT] 완료 | [FACT] fixture parity |
| skills | [FACT] local/plugin/legacy/direct invocation | [FACT] local/plugin/direct invocation 지원 | [FACT] 호환성 hardening |
| plugin manifests | [FACT] custom skills/commands path | [FACT] custom skills/commands path 지원 | [FACT] 호환성 hardening |
| command skills | [FACT] 지원 | [FACT] command root와 aliases 지원 | [FACT] 유지 |
| shell extension | [FACT] opt-in | [FACT] opt-in 구현 | [FACT] 유지 |
| tool hooks | [FACT] command/http/model + session hooks | [FACT] shell/http/model tool hooks와 session hook context 지원 | [FACT] 유지 |
| web tools | [FACT] built-in web_fetch/web_search | [FACT] 존재 | [FACT] 옵션/limit parity |
| providers | [FACT] deterministic/openai/apixy | [FACT] deterministic/chatgpt/openai/apixy 지원 | [FACT] release 환경 검증 |
| CLI surface | [FACT] corecli 중심 | [FACT] asa subcommands | [FACT] ASA 유지 + alias 추가 |

## 4. 구현 로드맵

### Phase 1. Skill substrate

- [FACT] `SkillInventory`, `SkillInfo`, `SkillManifest`, `PluginSpec` 추가
- [FACT] selector normalization: `NAME`, `/NAME`, `$NAME`, `plugin:skill`
- [FACT] plugin manifest `name`, `skills`, `commands`, `hooks` 해석
- [FACT] `references/` bounded inline

### Phase 2. CLI integration

- [FACT] `asa run`에 direct invocation 추가
- [FACT] `--skill-list`, `--skill-dir`, `--skill-command-dir`, `--skill-plugin` alias 추가
- [FACT] 기존 `--skill-root`, `--command-root`, `--skill-plugin-root` 유지

### Phase 3. Hook and shell extension

- [FACT] inline/fenced shell preprocessor 추가
- [FACT] `SessionStart`, `UserPromptSubmit` command hooks 추가
- [FACT] 기존 tool hooks와 plugin root discovery 통합

### Phase 4. Provider surface

- [FACT] deterministic provider 추가
- [FACT] `--provider deterministic|chatgpt|openai|apixy`
- [FACT] `provider-status` 추가

### Phase 5. Guardrails and parity hardening

- [FACT] fixture 기반 parity tests 추가
- [FACT] 구조/위생/문서 정합성 guard 추가

## 5. 테스트 및 수용 기준

- [FACT] `swift test` 통과
- [FACT] `swift run asa run ...` smoke 통과
- [FACT] local plugin fixture에서 direct invocation, manifest custom path, references inline, hooks, shell preprocessor 동작
- [FACT] deterministic provider smoke와 fake `/v1/responses` relay smoke 추가
- [FACT] 새 문서가 generated/runtime artifacts를 명시적으로 분리 기록

## 6. [UNKNOWN] 항목

- [UNKNOWN] 실제 설치된 Claude plugin 폴더 전부와의 동작 동일성은 코드상 확인 불가
- [UNKNOWN] 실환경 Claude CLI와의 slash command/marketplace metadata 차이는 실제 설치 환경 smoke 없이는 확정 불가
- [UNKNOWN] operator 환경의 live provider/auth 정책 변경 여부는 코드상 확인 불가
