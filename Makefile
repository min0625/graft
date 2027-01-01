# Strip the leading "v" like GoReleaser's {{.Version}}, so that `graft --version` prints the same
# string for local builds and released binaries.
VERSION ?= $(shell (git describe --tags --exact-match 2>/dev/null || git rev-parse --short HEAD) | sed 's/^v//')
COMMIT ?= $(shell git rev-parse HEAD)
LDFLAGS ?= -s -w -X main.version=$(VERSION) -X main.commit=$(COMMIT)
NEW_FROM_REV ?= HEAD

# Lint under each GOOS that has build-tagged source, so that no file is skipped.
LINT_GOOS ?= linux windows

.PHONY: build
build:
	mkdir -p ./bin/
	CGO_ENABLED=0 go build -trimpath -ldflags="$(LDFLAGS)" -o ./bin/ ./cmd/graft

# golangci-lint also fails on an unknown revision, but it reports every issue in the repository. This
# guard gives a clear message instead.
.PHONY: check-rev
check-rev:
	@git rev-parse --verify --quiet '$(NEW_FROM_REV)^{commit}' >/dev/null || \
		{ echo "NEW_FROM_REV=$(NEW_FROM_REV) is not a valid revision" >&2; exit 1; }

# Tidy first: a stale go.mod fails the type check, and then --fix repairs nothing. Tidy again after:
# exptostd can replace the last x/exp import. The final lint reports what --fix could not repair.
.PHONY: fix
fix: check-rev
	go mod tidy
	for goos in $(LINT_GOOS); do GOOS=$$goos golangci-lint run --new-from-rev=$(NEW_FROM_REV) --fix ./... || exit 1; done
	go mod tidy
	@$(MAKE) --no-print-directory lint

.PHONY: lint
lint: check-rev
	golangci-lint config verify
	for goos in $(LINT_GOOS); do GOOS=$$goos golangci-lint run --new-from-rev=$(NEW_FROM_REV) ./... || exit 1; done

.PHONY: test
test:
	go test -race -failfast ./...

.PHONY: cover
cover:
	go test -race -covermode=atomic -coverpkg=./... -coverprofile=coverage.out ./...
	go tool cover -func=coverage.out

.PHONY: cover-html
cover-html: cover
	go tool cover -html=coverage.out -o coverage.html

.PHONY: check-tidy
check-tidy:
	go mod tidy -diff

# NEW_FROM_REV given on the command line reaches the `make lint` hook through MAKEFLAGS.
.PHONY: check
check:
	prek run --all-files --show-diff-on-failure

.PHONY: release
release:
	goreleaser release --clean

.PHONY: release-snapshot
release-snapshot:
	goreleaser release --snapshot --clean
