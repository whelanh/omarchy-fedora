# shellcheck shell=bash
# Builds the Go programs upstream keeps under cmd/ (cmd/omarchy-theme/ becomes
# omarchy-theme-core). Upstream's Arch package compiles them; the omarchy-*
# commands that only `exec omarchy-<name>-core` do nothing without them. The
# theme commands became such wrappers in upstream #24936.
#
#   omarchy_fedora_has_go_cores <upstream tree>
#   omarchy_fedora_build_go_cores <upstream tree> <output directory>
#   omarchy_fedora_missing_go_cores <bin directory>
#
# Built with upstream's flags, offline (the mock build has no network, and the
# modules use only the standard library: one that gains a dependency fails here
# and needs a decision). Fedora 44 ships Go 1.26 while upstream declares 1.27,
# so a newer `go` line is lowered to the installed Go, as
# fedora/rpm/omarchy-speedtest does. Code that really needs the newer Go then
# fails to compile.

omarchy_fedora_has_go_cores() {
  compgen -G "$1/cmd/*/go.mod" >/dev/null
}

omarchy_fedora_build_go_cores() {
  local upstream="$1" out="$2" mod name have want tmp
  omarchy_fedora_has_go_cores "$upstream" || return 0
  command -v go >/dev/null || { echo "go-cores: $upstream/cmd needs Go to build (golang)" >&2; return 1; }
  have="$(go env GOVERSION | sed -nE 's/^go1\.([0-9]+).*/\1/p')"
  [ -n "$have" ] || { echo "go-cores: cannot read the Go version" >&2; return 1; }
  tmp="$(mktemp -d)" || return 1
  for mod in "$upstream"/cmd/*/go.mod; do
    name="$(basename "$(dirname "$mod")")"
    cp -r "$(dirname "$mod")" "$tmp/$name" || { rm -rf "$tmp"; return 1; }
    want="$(sed -nE 's/^go 1\.([0-9]+).*/\1/p' "$mod")"
    if [ "${want:-0}" -gt "$have" ]; then
      sed -i -E "s/^go 1\..*/go 1.$have/; /^toolchain /d" "$tmp/$name/go.mod"
    fi
    if ! (cd "$tmp/$name" && env GOCACHE="$tmp/cache" GOPATH="$tmp/gopath" GOTOOLCHAIN=local GOPROXY=off \
          GOFLAGS= CGO_ENABLED=0 go build -trimpath -buildvcs=false -o "$tmp/$name-core" .) ||
       ! install -D -m 0755 "$tmp/$name-core" "$out/$name-core"; then
      echo "go-cores: could not build $name-core" >&2
      rm -rf "$tmp"
      return 1
    fi
  done
  rm -rf "$tmp"
}

# Prints each core a command in <bin directory> runs that is not there.
omarchy_fedora_missing_go_cores() {
  local core
  # No match is the normal case for a tree without cores, not a failure.
  { grep -hoE '^exec omarchy-[a-z0-9-]+-core\b' "$1"/omarchy-* 2>/dev/null || true; } | sed 's/^exec //' | sort -u |
    while IFS= read -r core; do [ -x "$1/$core" ] || printf '%s\n' "$core"; done
}
