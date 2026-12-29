#!/usr/bin/env bats

load test_helper

setup() {
    setup_test_tmp
    load_repowatch
}

teardown() {
    teardown_test_tmp
}

# --- format_relative_date ---

@test "format_relative_date shortens standard git relative timestamps" {
    local out
    format_relative_date "12 seconds ago" out; [ "$out" = "12s" ]
    format_relative_date "5 minutes ago" out;  [ "$out" = "5m" ]
    format_relative_date "3 hours ago" out;    [ "$out" = "3h" ]
    format_relative_date "2 days ago" out;     [ "$out" = "2d" ]
    format_relative_date "4 weeks ago" out;    [ "$out" = "4w" ]
    format_relative_date "6 months ago" out;   [ "$out" = "6mo" ]
    format_relative_date "2 years ago" out;    [ "$out" = "2y" ]
    format_relative_date "1 year, 3 months ago" out; [ "$out" = "1y 3mo" ]
    format_relative_date "never" out;          [ "$out" = "never" ]
}

# --- load_config ---

@test "load_config parses standard and v0.77 config keys" {
    local cfg="${TEST_TMP}/repowatch.conf"
    cat >"$cfg" <<'EOF'
# comment line
repo_width = 30
dirty_only = true
preview_percent = 60
preview2_percent = 35 # trailing comment
refresh_interval = 0
editor = "hx"
EOF
    export REPOWATCH_CONFIG="$cfg"
    load_config

    [ "$CONFIG_REPO_WIDTH" -eq 30 ]
    [ "$CONFIG_DIRTY_ONLY" = "true" ]
    [ "$CONFIG_PREVIEW_PERCENT" -eq 60 ]
    [ "$CONFIG_PREVIEW2_PERCENT" -eq 35 ]
    [ "$CONFIG_REFRESH_INTERVAL" -eq 0 ]
    [ "$CONFIG_EDIT_TOOL" = "hx" ]
}

# --- is_git_repo ---

@test "is_git_repo detects git directories, .git files, and non-repos" {
    local repo="${TEST_TMP}/normal-repo"
    local worktree="${TEST_TMP}/wt-repo"
    local plain="${TEST_TMP}/plain-dir"

    create_test_repo "$repo"
    mkdir -p "$worktree" "$plain"
    echo "gitdir: /some/fake/path" >"$worktree/.git"

    is_git_repo "$repo"
    is_git_repo "$worktree"
    ! is_git_repo "$plain"
}

# --- get_repo_summary ---

@test "get_repo_summary reports clean, empty, and dirty states with porcelain=v2" {
    local clean="${TEST_TMP}/clean"
    local empty="${TEST_TMP}/empty"
    local dirty="${TEST_TMP}/dirty"

    create_test_repo "$clean" "clean commit"
    create_test_repo "$empty" "" "true"
    create_test_repo "$dirty" "dirty commit"

    # Staged, unstaged, and untracked changes
    echo "staged" >"$dirty/staged.txt"
    git -C "$dirty" add staged.txt
    echo "changed" >>"$dirty/README.md"
    echo "new" >"$dirty/untracked.txt"

    local out_clean out_empty out_dirty
    out_clean="$(get_repo_summary "$clean" false | strip_ansi)"
    [[ "$out_clean" == $'1\t'* ]]
    [[ "$out_clean" == *$'\t'"$clean" ]]
    [[ "$out_clean" == *"clean commit"* ]]

    # Clean repo is filtered out when dirty_filter=true
    [ -z "$(get_repo_summary "$clean" true)" ]

    out_empty="$(get_repo_summary "$empty" false | strip_ansi)"
    [[ "$out_empty" == *"(empty)"* ]]
    [[ "$out_empty" == *"No commits yet"* ]]
    [ -z "$(get_repo_summary "$empty" true)" ]

    out_dirty="$(get_repo_summary "$dirty" true | strip_ansi)"
    [[ "$out_dirty" == $'0\t'* ]]
    [[ "$out_dirty" == *"+1"* ]]
    [[ "$out_dirty" == *"~1"* ]]
    [[ "$out_dirty" == *"?1"* ]]
}

@test "get_repo_summary reports ahead and behind counts" {
    local remote="${TEST_TMP}/remote.git"
    local repo_a="${TEST_TMP}/repo_a"
    local repo_b="${TEST_TMP}/repo_b"

    git init -q --bare -b main "$remote"
    create_test_repo "$repo_a" "base commit"
    git -C "$repo_a" remote add origin "$remote"
    git -C "$repo_a" push -q -u origin main

    git clone -q "$remote" "$repo_b"
    git -C "$repo_b" config user.name "Test User"
    git -C "$repo_b" config user.email "test@example.com"

    # Make repo_a ahead by 1
    echo "a1" >"$repo_a/a1.txt"
    git -C "$repo_a" add a1.txt
    git -C "$repo_a" commit -q -m "ahead commit"

    local out_ahead
    out_ahead="$(get_repo_summary "$repo_a" true | strip_ansi)"
    [[ "$out_ahead" == $'0\t'* ]]
    [[ "$out_ahead" == *"${CONFIG_ICON_AHEAD}1"* ]]

    # Push from repo_a and fetch in repo_b so repo_b is behind by 1
    git -C "$repo_a" push -q origin main
    git -C "$repo_b" fetch -q origin

    local out_behind
    out_behind="$(get_repo_summary "$repo_b" true | strip_ansi)"
    [[ "$out_behind" == $'0\t'* ]]
    [[ "$out_behind" == *"${CONFIG_ICON_BEHIND}1"* ]]
}

@test "get_repo_summary sanitizes box-drawing delimiter │ in repo, branch, and commit" {
    local tricky="${TEST_TMP}/foo│bar"
    create_test_repo "$tricky" "feat: handle │ separator"

    local out row
    out="$(get_repo_summary "$tricky" false | strip_ansi)"
    # Check the displayed column text (field 3), leaving repo_dir path (field 4) untouched
    row="$(printf '%s\n' "$out" | cut -f3)"

    # Exactly 4 real column separators (5 columns total)
    local sep_count
    sep_count="$(printf '%s' "$row" | grep -o '│' | wc -l | tr -d ' ')"
    [ "$sep_count" -eq 4 ]
    [[ "$row" == *"foo|bar"* ]]
    [[ "$row" == *"handle | sep"* ]]
    [[ "$out" == *$'\t'"$tricky" ]]
}

# --- scan_repos (tmux-tea contract) ---

@test "scan_repos emits 3-line header and 2 tab-separated fields for tmux-tea" {
    local ws="${TEST_TMP}/ws"
    create_test_repo "${ws}/alpha" "alpha commit"
    create_test_repo "${ws}/beta" "beta commit"

    local output
    output="$("$REPOWATCH_BIN" --scan-helper "$ws")"

    # Header has 3 lines + 2 repo rows = 5 lines
    local line_count
    line_count="$(printf '%s\n' "$output" | wc -l | tr -d ' ')"
    [ "$line_count" -eq 5 ]

    # Every row has exactly 2 tab-separated fields
    local bad_tabs
    bad_tabs="$(printf '%s\n' "$output" | awk -F'\t' 'NF != 2 { count++ } END { print count+0 }')"
    [ "$bad_tabs" -eq 0 ]

    # Exact tmux-tea extraction pipeline returns both absolute repo paths
    local extracted
    extracted="$(printf '%s\n' "$output" | sed '1,3d' | awk -F'\t' '$NF ~ /^\// {print $NF}' | sort)"
    [ "$extracted" = "$(printf '%s\n%s' "${ws}/alpha" "${ws}/beta" | sort)" ]
}

# --- preview_repo_diff / preview_repo_diff_full ---

@test "preview_repo_diff exits 0 on clean tree and lists untracked files" {
    local repo="${TEST_TMP}/diff-repo"
    create_test_repo "$repo" "base"

    run "$REPOWATCH_BIN" --preview-diff "$repo"
    [ "$status" -eq 0 ]
    [[ "$(printf '%s' "$output" | strip_ansi)" == *"Clean working tree"* ]]

    echo "untracked content" >"$repo/extra.txt"
    run "$REPOWATCH_BIN" --preview-diff "$repo"
    [ "$status" -eq 0 ]
    [[ "$(printf '%s' "$output" | strip_ansi)" == *"Untracked (1):"* ]]
    [[ "$output" == *"extra.txt"* ]]
}

@test "preview_repo_diff_full exits 0 on clean tree and caps large diffs at 400 lines" {
    local repo="${TEST_TMP}/large-diff"
    create_test_repo "$repo" "base"

    run "$REPOWATCH_BIN" --preview-diff-full "$repo"
    [ "$status" -eq 0 ]
    [[ "$(printf '%s' "$output" | strip_ansi)" == *"Clean working tree"* ]]

    # Generate a >500-line unstaged diff
    seq 1 600 >"$repo/big.txt"
    git -C "$repo" add big.txt
    git -C "$repo" commit -q -m "add big.txt"
    seq 1 600 | awk '{print "line-" $1}' >"$repo/big.txt"

    # Hide delta if installed so we verify the raw git diff cap directly
    local line_count
    line_count="$(
        PATH="/usr/bin:/bin" "$REPOWATCH_BIN" --preview-diff-full "$repo" | wc -l | tr -d ' '
    )"
    # 1 header line ("Unstaged Diff:") + max 400 diff lines = 401
    [ "$line_count" -le 401 ]
    [ "$line_count" -ge 400 ]
}

# --- state helpers (dirty toggle & diff toggle) ---

@test "toggle-dirty-helper flips state between false and true" {
    local sd="${TEST_TMP}/state"
    mkdir -p "$sd"

    [ "$(read_dirty_state "$sd")" = "false" ]
    "$REPOWATCH_BIN" --toggle-dirty-helper "$sd"
    [ "$(read_dirty_state "$sd")" = "true" ]
    "$REPOWATCH_BIN" --toggle-dirty-helper "$sd"
    [ "$(read_dirty_state "$sd")" = "false" ]
}

@test "toggle-diff-helper flips diff_mode and returns change-preview2 action" {
    local sd="${TEST_TMP}/state"
    mkdir -p "$sd"

    [ "$(read_diff_mode "$sd")" = "stat" ]
    run "$REPOWATCH_BIN" --toggle-diff-helper "$sd" 6
    [ "$status" -eq 0 ]
    [ "$(read_diff_mode "$sd")" = "full" ]
    [[ "$output" == *"--preview-diff-full {6}"* ]]
    [[ "$output" == *"Full Diff"* ]]

    run "$REPOWATCH_BIN" --toggle-diff-helper "$sd" 6
    [ "$status" -eq 0 ]
    [ "$(read_diff_mode "$sd")" = "stat" ]
    [[ "$output" == *"--preview-diff {6}"* ]]
    [[ "$output" == *"Changes"* ]]
}

# --- fzf_has_custom_colors ---

@test "fzf_has_custom_colors detects FZF_DEFAULT_OPTS and FZF_DEFAULT_OPTS_FILE" {
    unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE
    ! fzf_has_custom_colors

    FZF_DEFAULT_OPTS="--height=80% --border"
    ! fzf_has_custom_colors

    FZF_DEFAULT_OPTS="--color=bg+:#313244"
    fzf_has_custom_colors

    unset FZF_DEFAULT_OPTS
    local opts_file="${TEST_TMP}/fzf.opts"
    echo "--color=hl:underline" >"$opts_file"
    FZF_DEFAULT_OPTS_FILE="$opts_file"
    fzf_has_custom_colors
}

# --- two-tier fzf version gating (0.77+ vs <0.77) ---

@test "main enables all 0.77+ features when fzf >= 0.77.0" {
    local ws="${TEST_TMP}/ws"
    local bin="${TEST_TMP}/bin-077"
    local log="${TEST_TMP}/args-077.txt"
    create_test_repo "${ws}/demo"
    create_stub_fzf "$bin" "0.77.0" "$log"

    unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE
    PATH="${bin}:${PATH}" "$REPOWATCH_BIN" --overview "$ws"

    local args
    args="$(cat "$log")"
    [[ "$args" == *"--preview2="* ]]
    [[ "$args" == *"--bind=ctrl-v:toggle-preview2"* ]]
    [[ "$args" == *"--bind=ctrl-f:transform("* ]]
    [[ "$args" == *"--bind=ctrl-x:exclude"* ]]
    [[ "$args" == *"--bind=ctrl-z:restore-excluded"* ]]
    [[ "$args" == *"--track"* ]]
    [[ "$args" == *"--id-nth=6"* ]]
    [[ "$args" == *"--accept-nth=6"* ]]
    [[ "$args" == *"--ghost="* ]]
    [[ "$args" == *"--footer="* ]]
    [[ "$args" == *"--footer-border=inline"* ]]
    [[ "$args" == *"--header-lines-border=inline"* ]]
    [[ "$args" == *"--list-border=rounded"* ]]
    [[ "$args" == *"--list-label="* ]]
    [[ "$args" == *"--info-command="* ]]
    [[ "$args" == *"--highlight-line"* ]]
    [[ "$args" == *"selected-hl:reverse"* ]]
    [[ "$args" == *"click-header:transform-nth("* ]]
    [[ "$args" == *"bg-transform-list-label("* ]]
    [[ "$args" == *"bg-transform-preview-label("* ]]
    [[ "$args" == *"every(30):bg-transform("* ]]
    [[ "$args" == *"reload-sync("* ]]
}

@test "main falls back cleanly when fzf < 0.77.0" {
    local ws="${TEST_TMP}/ws"
    local bin="${TEST_TMP}/bin-050"
    local log="${TEST_TMP}/args-050.txt"
    create_test_repo "${ws}/demo"
    create_stub_fzf "$bin" "0.50.0" "$log"

    unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE
    PATH="${bin}:${PATH}" "$REPOWATCH_BIN" --overview "$ws"

    local args
    args="$(cat "$log")"
    [[ "$args" == *"--preview="*"--preview-helper {2}"* ]]
    [[ "$args" == *"--header-lines=3"* ]]
    [[ "$args" == *"--color=hl:reverse,hl+:bold:reverse"* ]]
    [[ "$args" != *"selected-hl"* ]]
    [[ "$args" == *"+reload("* ]]
    [[ "$args" != *"reload-sync"* ]]
    [[ "$args" != *"--preview2="* ]]
    [[ "$args" != *"--accept-nth="* ]]
    [[ "$args" != *"--ghost="* ]]
    [[ "$args" != *"--footer="* ]]
    [[ "$args" != *"--track"* ]]
    [[ "$args" != *"--highlight-line"* ]]
    [[ "$args" != *"--info-command="* ]]
    [[ "$args" != *"click-header"* ]]
    [[ "$args" != *"every("* ]]
    [[ "$args" != *"ctrl-v:"* ]]
    [[ "$args" != *"ctrl-f:"* ]]
    [[ "$args" != *"ctrl-x:"* ]]
    [[ "$args" != *"ctrl-z:"* ]]
}
