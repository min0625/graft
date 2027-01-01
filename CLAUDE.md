# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What graft is

A language-agnostic dependency manager for git repositories (Go, single binary) — a replacement for git submodules. Users declare deps in `graft.toml`, graft resolves them go.mod-style (tags or pseudo-versions) and pins exact commit SHAs plus content hashes in `graft.lock`; `graft apply` reconciles the vendor directory to match the lockfile exactly.

**Current status: Milestones 1–4 implemented** — the full CLI (`init`/`add`/`remove`/`apply`/`lock`/`status`/`cache`), parallel apply, the per-project advisory lock, golden output tests, the release pipeline (`.goreleaser.yaml`, `install.sh`), and the global cache layer: the shared bare-repo cache (`internal/repocache`), the content-addressed store (`internal/store`, with reflink + `graft cache verify`/`prune`/`clean`), and link mode (`GRAFT_LINK_MODE`, registered in `internal/links`). Milestone 5 (ecosystem docs) is mostly done — the README already has CI usage examples (GitHub Actions, GitLab CI) and a comparison section; the documentation site remains unbuilt. The release pipeline is proven end-to-end (T3.4 done): `v0.0.1-beta.1` through `v0.0.1-beta.7` are published with multi-platform artifacts + `SHA256SUMS`. The project stays on a 0.x cadence (v0.0.1, v0.0.2, …) until it is very stable before cutting v1, but **from v0.0.1 on breaking changes are avoided**: the manifest/lockfile schema (`lock_version=1`), the content-hash algorithm, the §4.6 exit-code table and highest-code-wins rule, and the env-var names are frozen — only additive changes after v0.0.1 (the cache's internal layout is exempt; it is documented as safe to delete wholesale). See design.local §10.19 for the decision record. Homebrew packaging is dropped for now — script install only. The source of truth is the design spec: the normative design (§1–§9) lives in the version-controlled `docs/design.zh-TW.md` (authoritative) with an English translation in `docs/design.md` — read it before implementing anything. Docs that must stay consistent with the spec: `docs/design.md` (English translation — keep in sync with the zh-TW doc), `docs/requirements.md` (the traceability matrix — see below), `docs/testing.md` (black-box testing manual), `README.md`, `README.zh-TW.md`. When changing behavior or design, update all of them.

Spec ↔ implementation conformance is machine-enforced by two tests:
- `internal/clierr/spec_test.go` binds the §4.6 exit-code table in both design docs to the `clierr` constants; it fails if spec and implementation (or the two translations) drift.
- `internal/clierr/spec_coverage_test.go` parses `docs/requirements.md` (a flat table of `REQ-<AREA>-<TOKEN>` normative requirements) and scans `*_test.go` for `REQ-…` references (by convention in a `// spec: REQ-…` comment). It fails if any requirement has no covering test, or any test references an unknown ID. Adding a row to `requirements.md` therefore forces a covering test — this is the ratchet that drives spec coverage. The table currently covers the core install loop; remaining sections are filled in incrementally.

## Commands

Tool versions are pinned in [mise.toml](mise.toml) (Go, golangci-lint, gitleaks, goreleaser and prek); run `mise install` to set them up.

```bash
make check            # every prek hook over all tracked files (CI gate); the formatting hooks may rewrite files
make test             # go test -race -failfast ./...
make lint             # golangci-lint config verify + run under GOOS=linux and GOOS=windows (LINT_GOOS=linux for one)
make fix              # go mod tidy + golangci-lint --fix under both GOOS, then re-runs lint
make check-tidy       # go mod tidy -diff
make cover            # coverage profile (coverage.out) + per-function summary
make build            # build binary to ./bin/graft
make release          # goreleaser release --clean
make release-snapshot # goreleaser release --snapshot --clean (dry-run)

# single test
go test -race -run TestName ./internal/somepkg/
```

[.pre-commit-config.yaml](.pre-commit-config.yaml) is the single source of truth for what gets checked: `prek` runs it on `git commit`, and `make check` runs the same hooks over all tracked files. `check-tidy`, `lint` and `test` are hooks too, so never use `make check` as a hook entry: it would recurse.

Lint only checks files changed since `NEW_FROM_REV` (default `HEAD`); CI passes `HEAD^`, which is `main` before the change. Before opening a PR, run `make check NEW_FROM_REV=origin/main`. To lint the whole repo, run `golangci-lint run ./...` directly.

### Upgrading tools and actions

- Tools: change the version in `mise.toml`, run `mise lock`, and commit both files; CI installs with `--locked` and fails if they disagree. For Go, change `go.mod` too: it names the version that builds the releases. Dependabot does not cover mise.
- Actions: after changing any `uses:`, or adding or renaming a workflow, run `gh actions-lock` and commit `.github/workflows/actions.lock`; never edit that file by hand. Dependabot opens monthly pull requests for action updates.

### CI

- `check.yml`: `make check` on Linux, and `go test` on macOS and Windows. It also runs on `main`, to fill the caches that pull requests read.
- `coverage.yml`: `make cover` and the Codecov upload.
- `codeql.yml`: CodeQL for Go and the workflow files.
- `verify-lockfile.yml`: checks `actions.lock`.
- `release.yml`: GoReleaser, on a `v*.*.*` tag.

## Planned architecture (design spec §5)

CLI layer in `cmd/` (cobra: `init`, `add`, `remove`, `apply`, `lock`, `status`, `cache`) on top of `internal/` packages:

- `config` — `graft.toml` manifest read/write
- `lockfile` — `graft.lock` read/write (`lock_version`, per-dep `commit`/`time`/`hash`)
- `resolver` — ref resolution (tag / branch / partial SHA → full SHA; no ref → latest semver tag)
- `fetcher` — git clone/fetch into a per-user bare-repo cache, with a 3-step fallback fetch strategy (shallow SHA fetch → tag fetch → full fetch)
- `hasher` — sha256 content-tree hashing for the lockfile and the global content store
- `vendordir` — vendor directory reconciliation (parallel worker pool, atomic same-filesystem renames staged in `<vendor>/.graft-tmp`, copy/reflink or symlink/junction link mode)

Key invariants from the spec:

- Installs only ever use the locked commit SHA + content hash — a moving branch or re-pointed tag must never change what gets installed.
- `graft apply` never modifies the lockfile; `graft status` is read-only and makes no network requests.
- Mutating commands take a per-project advisory lock stored in the global cache (`GRAFT_CACHE_DIR`), never in the repo.
- The global cache (bare repos + content store keyed by hash) is purely a performance layer — deleting it must always be safe.
- Defined exit codes (spec §4.6): e.g. 2 = lockfile missing/out of sync, 4 = integrity (hash) failure.

## Conventions

- Every Go file starts with the license header: `// Copyright 2026 The Graft Authors` (the `goheader` linter checks it and accepts any 20xx year).
- The golangci-lint config ([.golangci.yaml](.golangci.yaml)) is strict and curated: gofumpt + golines (120 cols), `wsl_v5`, `testpackage` (tests go in `_test` packages), `interface{}` is rewritten to `any`. Run `make fix` before committing.
- The project is still open to design changes — better alternatives to the current spec are welcome to propose, but keep all documents (spec, translations, READMEs, tasks) in sync when anything changes.
