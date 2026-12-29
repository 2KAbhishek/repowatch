#!/usr/bin/env bash

REPOWATCH_BIN="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)/repowatch.sh"

load_repowatch() {
    # shellcheck source=../repowatch.sh
    source "$REPOWATCH_BIN"
    # Keep errexit enabled: bats relies on set -eE to detect failing assertions in @test blocks.
    set -eE
    # Force deterministic HOME/config so host dotfiles never leak into tests.
    export REPOWATCH_CONFIG="${TEST_TMP}/nonexistent-config"
}

setup_test_tmp() {
    TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/repowatch-test.XXXXXX")"
    export TEST_TMP
}

teardown_test_tmp() {
    if [ -n "${TEST_TMP:-}" ] && [ -d "$TEST_TMP" ]; then
        rm -rf "$TEST_TMP"
    fi
}

strip_ansi() {
    sed -E $'s/\x1b\\[[0-9;]*[[:alpha:]]//g'
}

create_test_repo() {
    local dir="$1"
    local commit_msg="${2:-initial commit}"
    local empty="${3:-false}"

    mkdir -p "$dir"
    git -C "$dir" init -q -b main
    git -C "$dir" config user.name "Test User"
    git -C "$dir" config user.email "test@example.com"

    if [ "$empty" != "true" ]; then
        echo "hello" >"$dir/README.md"
        git -C "$dir" add README.md
        git -C "$dir" commit -q -m "$commit_msg"
    fi
}

create_stub_fzf() {
    local bin_dir="$1"
    local ver="$2"
    local log_file="$3"

    mkdir -p "$bin_dir"
    cat >"${bin_dir}/fzf" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
    echo "${ver} (stub)"
    exit 0
fi
printf '%s\n' "\$@" >"${log_file}"
exit 0
EOF
    chmod +x "${bin_dir}/fzf"
}
