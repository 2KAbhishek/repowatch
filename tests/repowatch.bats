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
    [[ "$out_empty" == $'1\t0\t'* ]]
    [[ "$out_empty" == *"main"* ]]
    [[ "$out_empty" == *"never"* ]]
    [[ "$out_empty" == *"No commits"* ]]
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

# --- find_repo_dirs ---

@test "find_repo_dirs handles non-recursive, recursive max_depth, and nested fallback" {
    local ws="${TEST_TMP}/ws"
    local projects="${TEST_TMP}/projects"
    local -a dirs

    create_test_repo "${ws}/alpha"
    create_test_repo "${ws}/beta"
    create_test_repo "${ws}/group/nested"
    create_test_repo "${ws}/a/b/deep"

    # Non-recursive returns only direct child repos when any exist
    find_repo_dirs "$ws" false dirs 3
    [ "${#dirs[@]}" -eq 2 ]
    [ "${dirs[0]}" = "${ws}/alpha" ]
    [ "${dirs[1]}" = "${ws}/beta" ]

    # Recursive honors max_depth (.git is at repo depth + 1)
    find_repo_dirs "$ws" true dirs 2
    [ "${#dirs[@]}" -eq 2 ]
    [ "${dirs[0]}" = "${ws}/alpha" ]
    [ "${dirs[1]}" = "${ws}/beta" ]

    find_repo_dirs "$ws" true dirs 3
    [ "${#dirs[@]}" -eq 3 ]
    [ "${dirs[0]}" = "${ws}/alpha" ]
    [ "${dirs[1]}" = "${ws}/beta" ]
    [ "${dirs[2]}" = "${ws}/group/nested" ]

    find_repo_dirs "$ws" true dirs 4
    [ "${#dirs[@]}" -eq 4 ]
    [ "${dirs[0]}" = "${ws}/a/b/deep" ]

    # Fallback recursive scan when top-level has no direct git repos
    create_test_repo "${projects}/group/one"
    create_test_repo "${projects}/group/two"
    create_test_repo "${projects}/a/b/deep"

    find_repo_dirs "$projects" false dirs 3
    [ "${#dirs[@]}" -eq 2 ]
    [ "${dirs[0]}" = "${projects}/group/one" ]
    [ "${dirs[1]}" = "${projects}/group/two" ]
}

@test "find_repo_dirs deduplicates results and includes target_dir when it is a repo" {
    local parent="${TEST_TMP}/parent-repo"
    local -a dirs

    create_test_repo "$parent"
    create_test_repo "${parent}/child"

    find_repo_dirs "$parent" false dirs 3
    [ "${#dirs[@]}" -eq 2 ]
    [ "${dirs[0]}" = "$parent" ]
    [ "${dirs[1]}" = "${parent}/child" ]

    # Stub find to emit duplicate .git paths and verify sort -u deduplication
    local bin="${TEST_TMP}/bin-find"
    mkdir -p "$bin"
    cat >"${bin}/find" <<EOF
#!/usr/bin/env bash
printf '%s\n' "${parent}/.git" "${parent}/child/.git" "${parent}/.git"
EOF
    chmod +x "${bin}/find"

    PATH="${bin}:${PATH}" find_repo_dirs "$parent" true dirs 3
    [ "${#dirs[@]}" -eq 2 ]
    [ "${dirs[0]}" = "$parent" ]
    [ "${dirs[1]}" = "${parent}/child" ]
}

# --- scan_repos (dirty filter & empty states) ---

@test "scan_repos dirty-only filter hides clean repos and keeps dirty, ahead, and behind" {
    local ws="${TEST_TMP}/ws"
    local remote="${TEST_TMP}/remote.git"

    git init -q --bare -b main "$remote"
    create_test_repo "${ws}/clean" "clean commit"
    create_test_repo "${ws}/dirty" "dirty commit"
    create_test_repo "${ws}/ahead" "ahead base"
    git -C "${ws}/ahead" remote add origin "$remote"
    git -C "${ws}/ahead" push -q -u origin main

    git clone -q "$remote" "${ws}/behind"
    git -C "${ws}/behind" config user.name "Test User"
    git -C "${ws}/behind" config user.email "test@example.com"

    # Dirty repo has an untracked file
    echo "untracked" >"${ws}/dirty/file.txt"

    # Ahead repo has a new unpushed commit
    echo "ahead" >"${ws}/ahead/a.txt"
    git -C "${ws}/ahead" add a.txt
    git -C "${ws}/ahead" commit -q -m "local ahead"

    # Advance remote via a separate clone and fetch in behind repo
    local pusher="${TEST_TMP}/pusher"
    git clone -q "$remote" "$pusher"
    git -C "$pusher" config user.name "Test User"
    git -C "$pusher" config user.email "test@example.com"
    echo "remote" >"${pusher}/r.txt"
    git -C "$pusher" add r.txt
    git -C "$pusher" commit -q -m "remote update"
    git -C "$pusher" push -q origin main
    git -C "${ws}/behind" fetch -q origin

    local out
    out="$("$REPOWATCH_BIN" --scan-helper "$ws" false true | sed '1,3d' | strip_ansi)"
    [[ "$out" != *"${ws}/clean"* ]]
    [[ "$out" == *"${ws}/dirty"* ]]
    [[ "$out" == *"${ws}/ahead"* ]]
    [[ "$out" == *"${ws}/behind"* ]]
}

@test "scan_repos reports empty directory and all-clean state" {
    local empty_ws="${TEST_TMP}/empty-ws"
    local clean_ws="${TEST_TMP}/clean-ws"
    mkdir -p "$empty_ws"
    create_test_repo "${clean_ws}/only-clean" "clean commit"

    local out_empty out_clean
    out_empty="$("$REPOWATCH_BIN" --scan-helper "$empty_ws" false false | strip_ansi)"
    [[ "$out_empty" == *"No git repositories found"* ]]

    out_clean="$("$REPOWATCH_BIN" --scan-helper "$clean_ws" false true | strip_ansi)"
    [[ "$out_clean" == *"All repositories clean"* ]]
}

# --- sync_single_repo ---

@test "sync_single_repo fast-forward pulls when behind and worktree is clean" {
    local remote="${TEST_TMP}/remote.git"
    local repo_a="${TEST_TMP}/repo_a"
    local repo_b="${TEST_TMP}/repo_b"

    git init -q --bare -b main "$remote"
    create_test_repo "$repo_a" "base"
    git -C "$repo_a" remote add origin "$remote"
    git -C "$repo_a" push -q -u origin main

    git clone -q "$remote" "$repo_b"
    git -C "$repo_b" config user.name "Test User"
    git -C "$repo_b" config user.email "test@example.com"

    echo "upstream change" >"$repo_a/upstream.txt"
    git -C "$repo_a" add upstream.txt
    git -C "$repo_a" commit -q -m "upstream commit"
    git -C "$repo_a" push -q origin main

    run sync_single_repo "$repo_b"
    [ "$status" -eq 0 ]
    [ "$(git -C "$repo_b" rev-parse HEAD)" = "$(git -C "$repo_a" rev-parse HEAD)" ]
    [ -f "$repo_b/upstream.txt" ]
}

@test "sync_single_repo skips pull when behind and worktree is dirty" {
    local remote="${TEST_TMP}/remote.git"
    local repo_a="${TEST_TMP}/repo_a"
    local repo_b="${TEST_TMP}/repo_b"

    git init -q --bare -b main "$remote"
    create_test_repo "$repo_a" "base"
    git -C "$repo_a" remote add origin "$remote"
    git -C "$repo_a" push -q -u origin main

    git clone -q "$remote" "$repo_b"
    git -C "$repo_b" config user.name "Test User"
    git -C "$repo_b" config user.email "test@example.com"

    local old_head
    old_head="$(git -C "$repo_b" rev-parse HEAD)"

    echo "upstream change" >"$repo_a/upstream.txt"
    git -C "$repo_a" add upstream.txt
    git -C "$repo_a" commit -q -m "upstream commit"
    git -C "$repo_a" push -q origin main

    echo "local uncommitted edit" >>"$repo_b/README.md"

    run sync_single_repo "$repo_b"
    [ "$status" -eq 0 ]
    [ "$(git -C "$repo_b" rev-parse HEAD)" = "$old_head" ]
    [ ! -f "$repo_b/upstream.txt" ]
    [[ "$(cat "$repo_b/README.md")" == *"local uncommitted edit"* ]]
}

@test "sync_single_repo pushes when ahead of remote" {
    local remote="${TEST_TMP}/remote.git"
    local repo_a="${TEST_TMP}/repo_a"

    git init -q --bare -b main "$remote"
    create_test_repo "$repo_a" "base"
    git -C "$repo_a" remote add origin "$remote"
    git -C "$repo_a" push -q -u origin main

    echo "local commit" >"$repo_a/local.txt"
    git -C "$repo_a" add local.txt
    git -C "$repo_a" commit -q -m "ahead commit"

    run sync_single_repo "$repo_a"
    [ "$status" -eq 0 ]
    [ "$(git -C "$remote" rev-parse main)" = "$(git -C "$repo_a" rev-parse HEAD)" ]
}

# --- init_config ---

@test "init_config creates config when missing and preserves existing file" {
    local tmp_xdg="${TEST_TMP}/xdg"
    local tmp_home="${TEST_TMP}/home"
    local cfg="${tmp_xdg}/repowatch/config"
    local example="$(dirname "$REPOWATCH_BIN")/repowatch.conf.example"

    run env XDG_CONFIG_HOME="$tmp_xdg" HOME="$tmp_home" "$REPOWATCH_BIN" --init-config
    [ "$status" -eq 0 ]
    [ -f "$cfg" ]
    cmp -s "$example" "$cfg"

    local sentinel="# custom config"
    printf '%s\n' "$sentinel" >"$cfg"

    run env XDG_CONFIG_HOME="$tmp_xdg" HOME="$tmp_home" "$REPOWATCH_BIN" --init-config
    [ "$status" -eq 0 ]
    [[ "$(printf '%s' "$output" | strip_ansi)" == *"already exists"* ]]
    [ "$(cat "$cfg")" = "$sentinel" ]

    # Falls back to $HOME/.config/repowatch/config when XDG_CONFIG_HOME is unset
    run env -u XDG_CONFIG_HOME HOME="$tmp_home" "$REPOWATCH_BIN" --init-config
    [ "$status" -eq 0 ]
    [ -f "${tmp_home}/.config/repowatch/config" ]
    cmp -s "$example" "${tmp_home}/.config/repowatch/config"
}

# --- display_help, --version, unknown option ---

@test "CLI handles help, version, and unknown options" {
    run "$REPOWATCH_BIN" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: repowatch"* ]]
    [[ "$output" == *"Options:"* ]]

    run "$REPOWATCH_BIN" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Keybindings"* ]]

    run "$REPOWATCH_BIN" -v
    [ "$status" -eq 0 ]
    [ "$output" = "repowatch v${VERSION}" ]

    run "$REPOWATCH_BIN" --version
    [ "$status" -eq 0 ]
    [ "$output" = "repowatch v${VERSION}" ]

    run "$REPOWATCH_BIN" --unknown-flag
    [ "$status" -eq 1 ]
    [[ "$(printf '%s' "$output" | strip_ansi)" == *"Unknown option: --unknown-flag"* ]]
}

# --- preview_repo_status & preview_repo ---

@test "preview_repo_status reports remote, status, unpushed commits, and recent commits" {
    local remote="${TEST_TMP}/remote.git"
    local repo="${TEST_TMP}/preview-status"

    git init -q --bare -b main "$remote"
    create_test_repo "$repo" "initial preview commit"
    git -C "$repo" remote add origin "$remote"
    git -C "$repo" push -q -u origin main

    run "$REPOWATCH_BIN" --preview-status "$repo"
    [ "$status" -eq 0 ]
    local clean_out
    clean_out="$(printf '%s' "$output" | strip_ansi)"
    [[ "$clean_out" == *"$repo"* ]]
    [[ "$clean_out" == *"$remote"* ]]
    [[ "$clean_out" == *"Git Status:"* ]]
    [[ "$clean_out" == *"Recent Commits:"* ]]
    [[ "$clean_out" == *"initial preview commit"* ]]
    [[ "$clean_out" == *"(Test User)"* ]]
    [[ "$clean_out" != *"Unpushed Commits"* ]]

    # Add an unpushed commit and dirty working tree changes
    echo "unpushed" >"$repo/unpushed.txt"
    git -C "$repo" add unpushed.txt
    git -C "$repo" commit -q -m "my unpushed commit"
    echo "dirty" >>"$repo/README.md"
    echo "new" >"$repo/untracked.txt"

    run "$REPOWATCH_BIN" --preview-status "$repo"
    [ "$status" -eq 0 ]
    local dirty_out
    dirty_out="$(printf '%s' "$output" | strip_ansi)"
    [[ "$dirty_out" == *"Unpushed Commits (1):"* ]]
    [[ "$dirty_out" == *"my unpushed commit"* ]]
    [[ "$dirty_out" == *"README.md"* ]]
    [[ "$dirty_out" == *"untracked.txt"* ]]
}

@test "preview_repo shows status and changes summary for clean and dirty repos" {
    local repo="${TEST_TMP}/preview-full"
    create_test_repo "$repo" "base commit"

    run "$REPOWATCH_BIN" --preview-helper "$repo"
    [ "$status" -eq 0 ]
    local clean_out
    clean_out="$(printf '%s' "$output" | strip_ansi)"
    [[ "$clean_out" == *"No remote"* ]]
    [[ "$clean_out" == *"base commit"* ]]
    [[ "$clean_out" != *"Changes Summary:"* ]]

    echo "staged data" >"$repo/staged.txt"
    git -C "$repo" add staged.txt
    echo "unstaged edit" >>"$repo/README.md"

    run "$REPOWATCH_BIN" --preview-helper "$repo"
    [ "$status" -eq 0 ]
    local dirty_out
    dirty_out="$(printf '%s' "$output" | strip_ansi)"
    [[ "$dirty_out" == *"Changes Summary:"* ]]
    [[ "$dirty_out" == *"Staged:"* ]]
    [[ "$dirty_out" == *"staged.txt"* ]]
    [[ "$dirty_out" == *"Unstaged:"* ]]
    [[ "$dirty_out" == *"README.md"* ]]
}

# --- resolve_header_nth ---

@test "resolve_header_nth maps column header words and toggles active column" {
    local got
    got="$(FZF_CLICK_HEADER_WORD="Repository" FZF_NTH="" resolve_header_nth)"; [ "$got" = "1" ]
    got="$(FZF_CLICK_HEADER_WORD="repo" FZF_NTH="" resolve_header_nth)";       [ "$got" = "1" ]
    got="$(FZF_CLICK_HEADER_WORD="Status" FZF_NTH="" resolve_header_nth)";     [ "$got" = "2" ]
    got="$(FZF_CLICK_HEADER_WORD="BRANCH" FZF_NTH="" resolve_header_nth)";     [ "$got" = "3" ]
    got="$(FZF_CLICK_HEADER_WORD="Updated" FZF_NTH="" resolve_header_nth)";    [ "$got" = "4" ]
    got="$(FZF_CLICK_HEADER_WORD="date" FZF_NTH="" resolve_header_nth)";       [ "$got" = "4" ]
    got="$(FZF_CLICK_HEADER_WORD="Last" FZF_NTH="" resolve_header_nth)";       [ "$got" = "5" ]
    got="$(FZF_CLICK_HEADER_WORD="Commit" FZF_NTH="" resolve_header_nth)";     [ "$got" = "5" ]

    # Clicking active column resets to 1..5
    got="$(FZF_CLICK_HEADER_WORD="Status" FZF_NTH="2" resolve_header_nth)";    [ "$got" = "1..5" ]

    # Falls back to FZF_CLICK_HEADER_NTH when word is unrecognized
    got="$(FZF_CLICK_HEADER_WORD="│" FZF_CLICK_HEADER_NTH="3" FZF_NTH="" resolve_header_nth)"; [ "$got" = "3" ]

    # Unrecognized word and empty/invalid nth resets to 1..5
    got="$(FZF_CLICK_HEADER_WORD="unknown" FZF_CLICK_HEADER_NTH="" FZF_NTH="" resolve_header_nth)"; [ "$got" = "1..5" ]
    got="$(FZF_CLICK_HEADER_WORD="unknown" FZF_CLICK_HEADER_NTH="9" FZF_NTH="" resolve_header_nth)"; [ "$got" = "1..5" ]
}

# --- open_in_browser ---

@test "open_in_browser normalizes SSH and HTTPS URLs and falls back to open" {
    local bin_xdg="${TEST_TMP}/bin-xdg"
    local bin_open="${TEST_TMP}/bin-open"
    local url_log="${TEST_TMP}/url.log"
    local repo="${TEST_TMP}/browser-repo"

    create_test_repo "$repo"

    mkdir -p "$bin_xdg"
    cat >"${bin_xdg}/xdg-open" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$1" >"${url_log}"
EOF
    chmod +x "${bin_xdg}/xdg-open"

    # No remote does not call opener
    PATH="${bin_xdg}:${PATH}" open_in_browser "$repo"
    wait
    [ ! -f "$url_log" ]

    # SSH remote URL
    git -C "$repo" remote add origin "git@github.com:owner/repo.git"
    PATH="${bin_xdg}:${PATH}" open_in_browser "$repo"
    wait
    [ "$(cat "$url_log")" = "https://github.com/owner/repo" ]

    # HTTPS remote URL with .git suffix
    rm -f "$url_log"
    git -C "$repo" remote set-url origin "https://github.com/owner/repo.git"
    PATH="${bin_xdg}:${PATH}" open_in_browser "$repo"
    wait
    [ "$(cat "$url_log")" = "https://github.com/owner/repo" ]

    # Fallback to `open` when `xdg-open` is unavailable
    rm -f "$url_log"
    mkdir -p "$bin_open"
    ln -s "$(command -v git)" "${bin_open}/git"
    cat >"${bin_open}/open" <<EOF
#!/bin/bash
printf '%s\n' "\$1" >"${url_log}"
EOF
    chmod +x "${bin_open}/open"

    PATH="${bin_open}" open_in_browser "$repo"
    wait
    [ "$(cat "$url_log")" = "https://github.com/owner/repo" ]
}

@test "scope_name_for_nth maps column numbers 1..5" {
    [ "$(scope_name_for_nth 1)" = "repo" ]
    [ "$(scope_name_for_nth 2)" = "status" ]
    [ "$(scope_name_for_nth 3)" = "branch" ]
    [ "$(scope_name_for_nth 4)" = "updated" ]
    [ "$(scope_name_for_nth 5)" = "commit" ]
    [ -z "$(scope_name_for_nth 6)" ]
}

@test "main falls back to tab delimiter when repo path contains box pipe │" {
    local root="$TEST_TMP/dir│pipe"
    local repo="$root/demo"
    mkdir -p "$repo"
    git -C "$repo" init -q
    git -C "$repo" config user.email "test@example.com"
    git -C "$repo" config user.name "Test"
    echo hi >"$repo/a.txt"
    git -C "$repo" add a.txt
    git -C "$repo" commit -qm "init"

    local args_log="$TEST_TMP/rw_pipe_args.txt"
    local bin_dir="$TEST_TMP/pipe_bin"
    mkdir -p "$bin_dir"
    cat >"$bin_dir/fzf" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
    echo "0.77.0 (stub)"
    exit 0
fi
printf '%s\n' "\$@" >"$args_log"
cat >/dev/null
printf 'esc\n\n'
EOF
    chmod +x "$bin_dir/fzf"

    run env PATH="$bin_dir:$PATH" bash "$REPOWATCH_BIN" "$root"
    [ "$status" -eq 0 ]
    grep -q -- $'--delimiter=\t' "$args_log"
    grep -q -- '--accept-nth=2' "$args_log"
    ! grep -q -- 'click-header:' "$args_log"
}

