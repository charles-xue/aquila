#!/bin/sh
set -eu

go=0
swift=0
text=0
for arg in "$@"; do
    case "$arg" in
        go) go=1 ;;
        swift) swift=1 ;;
        text) text=1 ;;
        --help)
            echo "Usage: scripts/check.sh [go] [swift] [text]"
            echo "go: licenses, gofmt, go vet, linters and unreachable functions for macOS, Windows and"
            echo "    Linux (the Linux engine on Linux only), layering and design rules. The linters are built"
            echo "    once into ~/.cache/tomoru-tools."
            echo "swift: type-checks the Swift engine (macOS), warnings as errors."
            echo "text: docs in pairs and true to the code, UI strings used and generated, no media or keys."
            echo "go runs text too. With none, all, swift only on macOS."
            exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done
if [ "$go$swift$text" = 000 ]; then
    go=1
    [ "$(uname -s)" = Darwin ] && swift=1
fi
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

tool() {
    dir="${TOMORU_TOOLS:-$HOME/.cache/tomoru-tools}/$1-$3"
    if [ ! -x "$dir/$1" ] && [ ! -x "$dir/$1.exe" ]; then
        (cd "$root/app" && GOBIN="$dir" go install "$2@$3") >&2
    fi
    echo "$dir/$1"
}

check_text() {
    (
        cd "$root/app"
        go test -count=1 text_test.go
        before=$(cat locales/*_gen.go | cksum)
        go tool mygo generate >/dev/null
        if [ "$(cat locales/*_gen.go | cksum)" != "$before" ]; then
            echo "The catalogs' generated code was stale; go tool mygo generate has rewritten app/locales: keep its changes." >&2
            exit 1
        fi
    )
}

remind_docs() {
    (
        cd "$root"
        changed=$({
            git diff --name-only HEAD
            git ls-files --others --exclude-standard
            if base=$(git merge-base HEAD origin/main 2>/dev/null); then git diff --name-only "$base" HEAD; fi
        } | sort -u)
        for f in $(echo "$changed" | grep -E '^(app|engine)/.*\.(go|swift)$' | grep -v '_test\.go$'); do
            for doc in $(git grep -l -F "$f" -- '*.md' ':!app/CHANGELOG.md'); do
                echo "$changed" | grep -qx "$doc" || echo "Note: $doc names $f, which changed; update it if what it says no longer holds." >&2
            done
        done
    )
}

test_adapters='^internal/core/coretest/'

has_program() {
    [ -n "$(go list -f '{{if eq .Name "main"}}main{{end}}' ./...)" ]
}

analyze() {
    go vet ./...
    "$lint" run --allow-serial-runners ./...
    has_program || return 0
    unreachable=$("$deadcode" ./...)
    unreachable=$(echo "$unreachable" | grep -v "$test_adapters" || true)
    for exported in $(grep -rhoE '^//export [A-Za-z0-9_]+' --include='*.go' . | cut -d' ' -f2); do
        unreachable=$(echo "$unreachable" | grep -v "unreachable func: $exported\$" || true)
    done
    if [ -n "$unreachable" ]; then
        echo "Nothing reaches these${GOOS:+ on $GOOS}: remove them, or move a test's helper to a _test.go file." >&2
        echo "$unreachable" >&2
        exit 1
    fi
}

if [ "$text" = 1 ] && [ "$go" = 0 ]; then
    check_text
    remind_docs
    echo "Text checks passed."
fi

if [ "$go" = 1 ]; then
    if ! command -v x86_64-w64-mingw32-gcc >/dev/null; then
        echo "Vetting the engines for Windows needs x86_64-w64-mingw32-gcc (brew install mingw-w64; on Debian/Ubuntu: apt install gcc-mingw-w64-x86-64)." >&2
        exit 2
    fi
    "$root/scripts/package-licenses.sh" --check
    unformatted=$(cd "$root" && gofmt -l app engine/asr engine/shared engine/windows engine/linux)
    if [ -n "$unformatted" ]; then
        echo "gofmt needed:" >&2
        echo "$unformatted" >&2
        exit 1
    fi
    lint=$(tool golangci-lint github.com/golangci/golangci-lint/v2/cmd/golangci-lint v2.15.0)
    deadcode=$(tool deadcode golang.org/x/tools/cmd/deadcode v0.52.0)
    (
        cd "$root/app"
        for target in darwin/arm64 windows/amd64 linux/amd64; do
            export GOOS="${target%/*}" GOARCH="${target#*/}" CGO_ENABLED=0
            analyze
        done
        unset GOOS GOARCH CGO_ENABLED
        go test -count=1 layers_test.go design_test.go comments_test.go
    )
    check_text
    for m in engine/asr engine/shared engine/windows engine/linux; do
        (
            cd "$root/$m"
            case $m in
            engine/windows) ;;
            engine/linux)
                if [ "$(uname -s)" = Linux ]; then
                    analyze
                fi
                exit 0 ;;
            *) analyze ;;
            esac
            export CGO_ENABLED=1 GOOS=windows GOARCH=amd64 CC=x86_64-w64-mingw32-gcc
            analyze
        )
    done
    remind_docs
    echo "Go checks passed."
fi

if [ "$swift" = 1 ]; then
    if [ "$(uname -s)" != Darwin ]; then
        echo "The Swift engine is checked on macOS 26 with Xcode 26." >&2
        exit 2
    fi
    cache=$(mktemp -d "${TMPDIR:-/tmp}/tomoru-check.XXXXXX")
    trap 'rm -rf "$cache"' EXIT HUP INT TERM
    export CLANG_MODULE_CACHE_PATH="$cache"
    swiftc -typecheck -warnings-as-errors -swift-version 5 -target "$(uname -m)-apple-macos26.0" -module-cache-path "$cache" \
        "$root"/engine/mac/Sources/tomoru-engine/*.swift
    echo "Swift checks passed."
fi
