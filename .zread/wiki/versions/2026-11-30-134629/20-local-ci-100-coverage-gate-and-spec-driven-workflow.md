This page documents the three interlocking systems that govern how code is produced and accepted in `zuraffa_code_editor`: a **local CI runner** that reproduces the GitHub Actions gate on a developer's machine, a **100% line-coverage gate** with a ratchet that forbids regression, and a **spec-driven workflow** (Spec Kit + extensions) that structures every feature, bug, and chore from specification to verified implementation. It is a developer-facing explanation-and-how-to: you will learn *why* each system exists, *how* the pieces fit, and *what commands* to run. It stops short of language internals or rendering architecture, which belong to the Deep Dive pages linked at the end.

## Why Local CI Exists

The private repositories in this fleet have **no GitHub Actions budget**, so every hosted `ci` run terminates in roughly three seconds with zero steps executed — the red check is noise, not signal. The project's answer is not to ignore CI but to run the *same* gate locally, so the question "is CI green?" has a truthful answer before a PR is ever opened. The canonical rule lives in `AGENTS.md` under the `local-ci` block, which instructs contributors to run `./scripts/local_ci.sh` and explains that a red hosted check "means nothing."

The script's own header states the rationale plainly and, crucially, defines the design constraint that keeps it honest: it does **not** duplicate the workflow. Instead it parses `.github/workflows/*` at run time, selects the workflow matching the simulated event (default `pull_request`), and executes that workflow's jobs and steps in order. Edit the workflow and the local run changes with it — there is no second copy to drift from.
Sources: [local_ci.sh](scripts/local_ci.sh#L2-L12), [AGENTS.md](AGENTS.md#L153-L173)

## How the Local Runner Stays Faithful to CI

The implementation is a single Bash entrypoint that re-execs itself into an embedded Python program via a heredoc, after resolving the repository root (preferring `LOCAL_CI_ROOT`, then `git rev-parse --show-toplevel`, then the parent of the script directory). The Python layer contains a deliberately small, indentation-based YAML reader that covers only the shape GitHub Actions files use — mappings, sequences, flow lists/maps, block scalars, quoted and plain scalars — and raises `YamlError` with a line number for anything it cannot read rather than guessing.

The following diagram shows the control flow from invocation to verdict. Each node maps to a concrete function in the script: argument parsing in `main`, workflow selection and parsing in `run`, per-step execution in `Runner.run_step`, and failure classification in `Runner.fail`.

```mermaid
flowchart TD
    A["./scripts/local_ci.sh [flags]"] --> B["main(argv) parses flags"]
    B --> C["run(args): pick workflow for event"]
    C --> D["parse_workflow(): YAML subset reader"]
    D --> E["Runner.run(): expand matrix, run jobs in order"]
    E --> F["run_step(): execute each step"]
    F --> G{"exit code == 0?"}
    G -->|yes| H["✓ record pass"]
    G -->|no| I{"all paths gitignored/untracked?"}
    I -->|yes, not --strict| J["⚠ LOCAL ONLY, not a CI failure"]
    I -->|no| K{"continue-on-error?"}
    K -->|yes| L["⚠ advisory, as in CI"]
    K -->|no| M["✗ fail; stop unless --keep-going"]
    H --> N["summary(); exit 1 if any failed else 0"]
    J --> N
    L --> N
    M --> N
```

Exit status is `0` only when every executed step passed and `1` otherwise; a missing or empty `.github/workflows` directory is reported as "there is no CI gate to run locally" and returns `2`. The `--list` flag prints each workflow's triggers and jobs without running anything, and `--plan` prints every step that *would* run and then stops.
Sources: [local_ci.sh](scripts/local_ci.sh#L58-L70), [local_ci.sh](scripts/local_ci.sh#L114-L118), [local_ci.sh](scripts/local_ci.sh#L2032-L2094), [local_ci.sh](scripts/local_ci.sh#L2097-L2158)

## What the Local Runner Refuses to Fake

A faithful local runner must be explicit about the gap between a macOS host and an `ubuntu-latest` runner. Rather than silently passing steps it cannot honour, the script prints each limitation on startup. The table below summarises the documented boundaries and the behaviour chosen for each.

| Dimension | CI reality | Local behaviour |
|---|---|---|
| Platform | `ubuntu-latest` (Linux) | Runs on the local host; step set identical, platform not. `sudo apt-get install` becomes a local presence probe (`APT_EQUIVALENTS`). |
| `${{ secrets.* }}` | Injected by GitHub | **Skipped** unless supplied for real via `LOCAL_CI_SECRET_<NAME>=…` or `LOCAL_CI_SECRETS="<NAME>,…"`; values masked to `***` in output. |
| Other `${{ … }}` contexts | Provided by the runner | Steps needing `inputs`/`vars`/`steps`/`needs`/`github.event` are **skipped** with the reason printed. |
| `uses:` actions | Executed | Not executed; toolchain setups become a version assertion, checkout/cache/artifact are noted as no-ops, others skipped by name. |
| `strategy.matrix` | Expanded by GitHub | Expanded as a cross product; `include` merges, `exclude` drops, as GitHub does. |
| `continue-on-error: true` | Advisory | Advisory locally, exactly as in CI. |
| Untracked paths | Absent (clean checkout) | A failure confined to gitignored/untracked paths is reported **LOCAL ONLY**, not a CI failure; `--strict` counts it anyway. |

The secret-handling path is the one context an operator can supply *for real*: names are printed but values are never echoed, and a value a step prints is masked to `***` in both the echoed and captured output, mirroring how GitHub masks secrets in a run log.
Sources: [local_ci.sh](scripts/local_ci.sh#L26-L56), [AGENTS.md](AGENTS.md#L175-L211), [local_ci.sh](scripts/local_ci.sh#L382-L401)

## Running the Gate Locally

The `local-ci` block in `AGENTS.md` is the canonical operator reference, and the script's `--help` output matches it. The commands below are the ones a contributor actually uses day to day.

| Command | Effect |
|---|---|
| `./scripts/local_ci.sh` | Run every job of the `pull_request` workflow, in order. |
| `./scripts/local_ci.sh --plan` | Print every step that would run; execute nothing. |
| `./scripts/local_ci.sh --list` | List workflows, triggers, and jobs in this repo. |
| `./scripts/local_ci.sh --job <id>` | Run a single job by its job id. |
| `./scripts/local_ci.sh --event push` | Simulate the `push`-triggered workflow. |
| `./scripts/local_ci.sh --keep-going` | Do not stop at the first failure. |
| `./scripts/local_ci.sh -v` | Echo each command before running it. |
| `./scripts/local_ci.sh --strict` | Count LOCAL-ONLY (untracked-path) failures as real. |

A companion fleet guard caps test concurrency at **2** (`flutter test --concurrency=2`), because one un-capped `flutter test` fan once starved the shared host's services. There is no config-file knob for `flutter test`, so the flag must be passed every time — and CI carries the same flag in the workflow. The canonical copy of the script lives in `arrrrny/forklift`; the repo copy is a synced mirror.
Sources: [AGENTS.md](AGENTS.md#L153-L215), [AGENTS.md](AGENTS.md#L217-L237)

## The 100% Coverage Gate

Coverage is enforced by a standalone Python tool, `tool/coverage_gate.py`, invoked from the workflow's `Coverage gate` step as `python3 tool/coverage_gate.py --min 100`. The tool reads `coverage/lcov.info` — the file `flutter test --coverage` writes — and computes line coverage the way `lcov` does: a `DA:<line>,<count>` entry is covered when its count is greater than zero, and not-applicable lines are simply absent from the lcov file. Exit codes are `0` (threshold met or not given), `1` (below threshold), and `2` (no coverage file or unreadable input).

The gate is fed by a CI step that first generates a **coverage helper test**: it writes `test/coverage_helper_test.dart` importing every file under `lib/` (excluding `*_web.dart`) so that dead or work-in-progress modules the public API never references still appear in `lcov.info` and are forced through the gate rather than silently omitted. The test step runs `flutter test --concurrency=2 --coverage`.
Sources: [coverage_gate.py](tool/coverage_gate.py#L1-L17), [dart.yaml](.github/workflows/dart.yaml#L60-L75), [dart.yaml](.github/workflows/dart.yaml#L90-L92)

### Exemptions: Short, Honest, and Proven

A 100% target is only credible if the few genuinely unreachable lines are declared explicitly and justified. The tool carries two exemption mechanisms, each with a strict "keep it short and honest" contract. `EXEMPT_FILES` lists whole files that cannot be covered on the test platform — for example `dartpad_analyzer.dart`, which reaches a network service unavailable in CI, and eight `wip`/`code` modules unreachable from the package's public API. `EXEMPT_LINES` lists individual unreachable lines, each pinned by line number and carrying its proof in a comment (e.g. a `matchAsPrefix` that cannot fail after `indexOf` matched, or a `ScrollablePositionedList` controller that can never be attached before assignment).

Exempted lines are removed from **both** the numerator and the denominator of their file, exactly as exempted files are removed from the gate entirely. Because entries are pinned by line number, they drift when a file changes — and the tool prints `stale line exemption` or `stale exemptions` when an entry matches nothing in the current lcov, which is precisely how past drift was caught and corrected.
Sources: [coverage_gate.py](tool/coverage_gate.py#L29-L137), [coverage_gate.py](tool/coverage_gate.py#L247-L275)

```mermaid
flowchart LR
    A["flutter test --coverage"] --> B["coverage/lcov.info"]
    B --> C["parse_lcov(): per-file covered/total"]
    B --> D["parse_lcov_lines(): per-line hit counts"]
    C --> E["Remove EXEMPT_FILES from gate"]
    D --> F["Remove EXEMPT_LINES from num + denom"]
    E --> G["pct = covered*100/total"]
    F --> G
    G --> H{"pct + 1e-9 < --min ?"}
    H -->|yes| I["exit 1: below required"]
    H -->|no| J["exit 0: OK"]
    D -.->|no match| K["print: stale line exemption"]
```

### The Ratchet: The Number Only Ever Rises

The gate is not merely a static threshold; it is a **ratchet**. The `Coverage gate` step runs the tool at `--min 100` and then mechanically refuses any PR that lowers the value below the base branch's. It reads the current `--min` with a `grep` against `dart.yaml`, fetches `origin/$GITHUB_BASE_REF`, reads the base value with the same `grep`, and fails with `::error::coverage gate lowered` if the current value is numerically smaller. On `push` events `GITHUB_BASE_REF` is empty, so there is nothing to compare against and the ratchet is a no-op. The measured baseline is recorded in the workflow comment: 100.00% (3633/3633 lines over 110 files); a new uncovered line must be either covered or proved dead via `EXEMPT_LINES`/`EXEMPT_FILES`.

The gate reports a number, and two further steps keep the *data* behind it: an `Upload coverage report` step archives `coverage/lcov.info` as a run artifact (so a failing run can be read for *which* lines, not just how many), and a `Codecov` step publishes the same file. The Codecov GitHub-check annotations are disabled in `.github/codecov.yml`, keeping the authoritative pass/fail on the gate itself.
Sources: [dart.yaml](.github/workflows/dart.yaml#L77-L105), [dart.yaml](.github/workflows/dart.yaml#L120-L134), [codecov.yml](.github/codecov.yml#L1-L3)

## The Spec-Driven Workflow

Alongside the CI gate, the repository is governed by a **Spec Kit** installation under `.specify/`, with the active feature pointer stored in `.specify/feature.json` and project configuration in `.specify/init-options.json` (here: integration `kimi`, `speckit_version` `0.12.8`, sequential feature numbering, `script: sh`). The workflow turns a natural-language description into a reviewed, test-backed implementation through a fixed sequence of commands, each backed by a skill under `.kimi-code/skills/` and a template under `.specify/templates/`.

The project constitution is deliberately minimal and sets the non-negotiable tone: **users first**, **Test-Driven Development is non-negotiable** (no implementation without a failing test that proves the need, with red recorded before green), **no silent behavior changes** (additive public API; breaking changes need a major version and an issue), and **small, reviewable PRs** whose reasoning lives in the `.specify/` artifacts.
Sources: [feature.json](.specify/feature.json#L1-L2), [init-options.json](.specify/init-options.json#L1-L9), [constitution.md](.specify/constitution.md#L1-L17)

### The Feature Lifecycle

Numbered features live under `specs/NNN-<slug>/` and begin with a `spec.md` copied from the spec template; the `create-new-feature.sh` script computes the next sequential number, creates the directory, copies the template, and persists the resolved path to `.specify/feature.json` so downstream commands (`plan`, `tasks`, `implement`) locate the feature without relying on branch-name conventions. The scripts resolve the repository root by searching upward for the `.specify/` marker (`common.sh:get_repo_root`), which prevents a parent repository from being used when Spec Kit is initialised in a subdirectory.

```mermaid
flowchart LR
    A["speckit.specify\n(description)"] --> B["specs/NNN-slug/spec.md\n+ requirements checklist"]
    B --> C["speckit.clarify\n(resolve markers)"]
    C --> D["speckit.plan\nplan.md"]
    D --> E["speckit.tasks\ntasks.md"]
    E --> F["speckit.tdd.plan\ntdd/test-list.md"]
    F --> G["speckit.implement\n(gated by gym + tdd.run)"]
    G --> H["speckit.tdd.verify\ntdd/verification.md"]
    H --> I["local_ci.sh + coverage gate"]
```

Each stage is a skill: `speckit-specify` generates the specification, runs a quality checklist, and caps `[NEEDS CLARIFICATION]` markers at three; `speckit-plan`, `speckit-tasks`, and `speckit-implement` carry the design forward. The spec template enforces measurable, technology-agnostic success criteria and testable functional requirements — the `009-re-editor-migration` spec is a worked example, with user stories, acceptance scenarios in Given/When/Then form, `FR-###` requirements, and `SC-###` success criteria.
Sources: [create-new-feature.sh](.specify/scripts/bash/create-new-feature.sh#L200-L268), [common.sh](.specify/scripts/bash/common.sh#L56-L73), [speckit-specify/SKILL.md](.kimi-code/skills/speckit-specify/SKILL.md#L55-L139), [spec.md](specs/009-re-editor-migration/spec.md#L92-L133)

### Extension Hooks: Deterministic Glue Between Stages

The `.specify/extensions.yml` file wires **hooks** that fire before and after each stage, so the workflow is deterministic rather than relying on the agent to remember steps. Installed extensions are `bug`, `chore`, `gh-triage`, `git`, `gym`, and `tdd`. Three hooks are **mandatory** (`optional: false`): `speckit.git.initialize` (before constitution) initialises the repository, `speckit.git.feature` (before specify) creates the feature branch, and `speckit.tdd.run` (before implement) drives the behavioural tasks through the red-green-refactor loop first. The optional `speckit.gym.gate` (also before implement, but `optional: true`) can block implementation until an operator clears a GYM gate. After `tasks`, `speckit.tdd.plan` derives `tdd/test-list.md`; after `implement`, `speckit.tdd.verify` audits TDD discipline. Git auto-commit hooks (`speckit.git.commit`) bracket nearly every stage to keep the working tree clean between steps.

| Hook point | Command | Optional | Purpose |
|---|---|---|---|
| before_constitution | `speckit.git.initialize` | no | Initialise the Git repository. |
| before_specify | `speckit.git.feature` | no | Create the feature branch first. |
| before_implement | `speckit.tdd.run` | no | Drive behaviours red→green before implementing. |
| before_implement | `speckit.gym.gate` | yes | Block until the GYM gate is cleared. |
| after_tasks | `speckit.tdd.plan` | yes | Generate `tdd/test-list.md`; make test tasks mandatory. |
| after_implement | `speckit.tdd.verify` | yes | Write `tdd/verification.md` (evidence, mutation, coverage). |

The `speckit-tdd-run` skill shows how the loop is executed: it detects whether the repo is "zuraffa-wired" (`zfa` present and a `.zfa.json` exists). When wired, it delegates to the deterministic `zfa tdd run` engine and the LLM only handles honest stops (compile errors, generation errors, not-green refactors). This repository's TDD profile records that it is **not** zuraffa-wired (no `.zfa.json`), so the engine is raw Flutter commands — `flutter test <path>` for a single test, `flutter test` for the suite, and `dart analyze --fatal-infos && dart format …` as the build/verify gate — and the fallback LLM-guided loop applies.
Sources: [extensions.yml](.specify/extensions.yml#L1-L83), [extensions.yml](.specify/extensions.yml#L156-L182), [speckit-tdd-run/SKILL.md](.kimi-code/skills/speckit-tdd-run/SKILL.md#L27-L100), [tdd-profile.md](.specify/memory/tdd-profile.md#L1-L24)

### Bug, Chore, and GYM Extensions

Not all work is a new feature. The **bug** extension (`Bug Triage Workflow`) provides a parallel pipeline — `assess`, `issue`, `fetch`, `fix`, `test`, `pr` — storing per-bug reports under `.specify/bugs/<slug>/` (the repo carries dozens of such slugs, e.g. `gutter-overflows-narrow-field`, the current feature pointer). `bug.fix` is only valid after an `assessment.md` exists and treats that assessment's remediation, files-to-change, and tests-to-add as its contract; with `tdd_enabled` it drives the fix and verification through the same TDD extension. The **chore** extension mirrors this for maintenance work (the repo's `ci-coverage-gate-hardening` chore is the origin of the ratchet described above), and the **gym** extension provides the `gate`/`init`/`warmup`/`run`/`drop` commands that can hold implementation behind an explicit operator checkpoint.
Sources: [bug/extension.yml](.specify/extensions/bug/extension.yml#L25-L50), [speckit.bug.fix.md](.specify/extensions/bug/commands/speckit.bug.fix.md#L35-L40), [gym](.specify/extensions/gym)

### How It Fits With Review and Release

The spec-driven workflow produces the artifacts; the **forklift pool** owns the merge. `AGENTS.md` forbids merging a PR by hand: the pool mints three tasks in order — `PR review`, `Apply review fixes`, then `Merge PR` — and the merge task refuses while reviewer findings are unaddressed. Contributors read the pool's board (loopback `http://127.0.0.1:8888/tasks`) for state rather than the PR page. Dependency waits are modelled as a `locked` status (declared with a `Depends on: owner/repo#123` line), never as a busy-wait, and defects in a shared package are fixed once at the package level and consumed downstream. This closes the loop: a spec-driven change is implemented test-first, held to 100% coverage by the local gate, and merged only through the reviewed pool pipeline.
Sources: [AGENTS.md](AGENTS.md#L39-L133)

## Where to Go Next

Having read how changes are specified, tested, gated, and merged, continue into the architecture that those changes touch. For the rendering and state model behind the code, read [Dual-Renderer Architecture: re_editor vs. TextField](9-dual-renderer-architecture-re_editor-vs-textfield) and [Document State & Offset Mapping](10-document-state-and-offset-mapping). For the test and verification internals that the TDD loop exercises, see [Undo/Redo History & Text Editing Lifecycle](18-undo-redo-history-and-text-editing-lifecycle). To understand why the migration specs exist and how the fork diverges from upstream, follow with [Migration Guides & Upstream Divergence](21-migration-guides-and-upstream-divergence).