#!/usr/bin/env bash

set -e

VERSION="1.0.0"
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"

# Color definitions (ANSI-C quoted for true terminal escape evaluation)
RED=$'\033[0;31m'
GREEN=$'\033[0;32m'
YELLOW=$'\033[0;33m'
BLUE=$'\033[0;34m'
PURPLE=$'\033[0;35m'
CYAN=$'\033[0;36m'
BOLD=$'\033[1m'
DIM=$'\033[2m'
NC=$'\033[0m' # No Color

SEP="${DIM}│${NC}"

DEFAULT_CONFIG_PATH="${XDG_CONFIG_HOME:-$HOME/.config}/repowatch/config"

# Configuration Defaults (overridden via ~/.config/repowatch/config or ~/.repowatchrc)
CONFIG_REPO_WIDTH=22
CONFIG_STATUS_WIDTH=10
CONFIG_BRANCH_WIDTH=10
CONFIG_DATE_WIDTH=7
CONFIG_COMMIT_WIDTH=48
CONFIG_MAX_DEPTH=3
CONFIG_PARALLEL_JOBS=16
CONFIG_DIRTY_ONLY=false
CONFIG_RECURSIVE=false
CONFIG_VIEW_TOOL="lazygit"
CONFIG_EDIT_TOOL="${EDITOR:-nvim}"
CONFIG_SESSION_TOOL="tea"
CONFIG_PREVIEW_PERCENT=50
CONFIG_PREVIEW2_PERCENT=45
CONFIG_REFRESH_INTERVAL=30

CONFIG_ICON_CLEAN=""
CONFIG_ICON_DIRTY=""
CONFIG_ICON_AHEAD=""
CONFIG_ICON_BEHIND=""
CONFIG_ICON_VIEW=""
CONFIG_ICON_SESSION=""
CONFIG_ICON_EDIT=""
CONFIG_ICON_WEB="󰖟"
CONFIG_ICON_SHELL=""
CONFIG_ICON_REFRESH="󰑓"
CONFIG_ICON_SYNC=""
CONFIG_ICON_UPSTREAM=""

FZF_VER_MAJOR=0
FZF_VER_MINOR=0
FZF_VER_PATCH=0

detect_fzf_version() {
    local raw ver
    raw="$(fzf --version 2>/dev/null || echo "0.0.0")"
    ver="${raw%% *}"
    IFS='.' read -r FZF_VER_MAJOR FZF_VER_MINOR FZF_VER_PATCH <<<"$ver"
    [[ "$FZF_VER_MAJOR" =~ ^[0-9]+$ ]] || FZF_VER_MAJOR=0
    [[ "$FZF_VER_MINOR" =~ ^[0-9]+$ ]] || FZF_VER_MINOR=0
    [[ "$FZF_VER_PATCH" =~ ^[0-9]+$ ]] || FZF_VER_PATCH=0
}

fzf_at_least() {
    local req_maj req_min req_pat
    IFS='.' read -r req_maj req_min req_pat <<<"$1"
    req_maj="${req_maj:-0}"
    req_min="${req_min:-0}"
    req_pat="${req_pat:-0}"

    if ((FZF_VER_MAJOR != req_maj)); then
        ((FZF_VER_MAJOR > req_maj))
        return
    fi
    if ((FZF_VER_MINOR != req_min)); then
        ((FZF_VER_MINOR > req_min))
        return
    fi
    ((FZF_VER_PATCH >= req_pat))
}

fzf_has_custom_colors() {
    if [[ "${FZF_DEFAULT_OPTS:-}" == *"--color"* ]]; then
        return 0
    fi
    if [ -n "${FZF_DEFAULT_OPTS_FILE:-}" ] && [ -r "$FZF_DEFAULT_OPTS_FILE" ] && grep -q -- '--color' "$FZF_DEFAULT_OPTS_FILE" 2>/dev/null; then
        return 0
    fi
    return 1
}

load_config() {
    local config_file="${REPOWATCH_CONFIG:-$DEFAULT_CONFIG_PATH}"
    [ ! -f "$config_file" ] && config_file="$HOME/.repowatchrc"
    [ ! -f "$config_file" ] && return 0

    while IFS='=' read -r key val || [ -n "$key" ]; do
        key="$(echo "$key" | tr -d '[:space:]')"
        [[ -z "$key" || "$key" == \#* ]] && continue
        val="${val%%#*}"
        val="$(echo "$val" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^["'\''\(]//' -e 's/["'\''\)]$//')"

        case "$key" in
        repo_width)       CONFIG_REPO_WIDTH="$val" ;;
        status_width)     CONFIG_STATUS_WIDTH="$val" ;;
        branch_width)     CONFIG_BRANCH_WIDTH="$val" ;;
        date_width)       CONFIG_DATE_WIDTH="$val" ;;
        commit_width)     CONFIG_COMMIT_WIDTH="$val" ;;
        max_depth)        CONFIG_MAX_DEPTH="$val" ;;
        parallel_jobs)    CONFIG_PARALLEL_JOBS="$val" ;;
        dirty_only)       CONFIG_DIRTY_ONLY="$val" ;;
        recursive)        CONFIG_RECURSIVE="$val" ;;
        view_tool)        CONFIG_VIEW_TOOL="$val" ;;
        edit_tool)        CONFIG_EDIT_TOOL="$val" ;;
        editor)           CONFIG_EDIT_TOOL="$val" ;;
        session_tool)     CONFIG_SESSION_TOOL="$val" ;;
        preview_percent)  CONFIG_PREVIEW_PERCENT="$val" ;;
        preview2_percent) CONFIG_PREVIEW2_PERCENT="$val" ;;
        refresh_interval) CONFIG_REFRESH_INTERVAL="$val" ;;
        icon_clean)       CONFIG_ICON_CLEAN="$val" ;;
        icon_dirty)       CONFIG_ICON_DIRTY="$val" ;;
        icon_ahead)       CONFIG_ICON_AHEAD="$val" ;;
        icon_behind)     CONFIG_ICON_BEHIND="$val" ;;
        icon_view)       CONFIG_ICON_VIEW="$val" ;;
        icon_session)    CONFIG_ICON_SESSION="$val" ;;
        icon_edit)       CONFIG_ICON_EDIT="$val" ;;
        icon_web)        CONFIG_ICON_WEB="$val" ;;
        icon_shell)      CONFIG_ICON_SHELL="$val" ;;
        icon_refresh)    CONFIG_ICON_REFRESH="$val" ;;
        icon_sync)       CONFIG_ICON_SYNC="$val" ;;
        icon_upstream)   CONFIG_ICON_UPSTREAM="$val" ;;
        esac
    done < "$config_file"
}

init_config() {
    local target_config="$DEFAULT_CONFIG_PATH"
    if [ -f "$target_config" ]; then
        echo -e "${YELLOW}Config file already exists:${NC} $target_config"
        return 0
    fi

    local script_dir
    script_dir="$(dirname "$SCRIPT_PATH")"
    local example_conf="$script_dir/repowatch.conf.example"

    if [ ! -f "$example_conf" ]; then
        example_conf="/usr/share/repowatch/repowatch.conf.example"
    fi

    if [ ! -f "$example_conf" ]; then
        echo -e "${RED}Error:${NC} Example config file 'repowatch.conf.example' not found." >&2
        exit 1
    fi

    mkdir -p "$(dirname "$target_config")"
    cp "$example_conf" "$target_config"
    echo -e "${GREEN}Created default config at:${NC} $target_config"
}

display_help() {
    cat <<EOF
repowatch: Interactive multi-repo monitor 󰊢 

Usage: repowatch [directory] [options]

If the target directory is a Git repository, it opens directly in view_tool (default: lazygit).
If not, repowatch scans child repositories and opens an interactive dashboard.

Arguments:
  directory               Directory to inspect (default: current directory)

Options:
  -d, --dirty             Show only repositories with uncommitted / unpushed changes
  -s, --session           Open repository as a tmux session (via tea/tmux)
  -r, --recursive [depth] Scan recursively for nested git repositories (default depth: 3)
  -o, --overview          Force overview mode even if inside a Git repository
  -i, --init-config       Generate default configuration file in ~/.config/repowatch/config
  -v, --version           Display version information
  -h, --help              Display this help message

Keybindings (in interactive mode):
  <Enter>                 View repository in view_tool (default: lazygit)
  <Ctrl-T>                Session: Open repository in session_tool (default: tea)
  <Ctrl-D>                Toggle dirty-only filter
  <Ctrl-E>                Edit repository in edit_tool / \$EDITOR
  <Ctrl-G>                Open repository remote in browser
  <Ctrl-O>                Open terminal / subshell in repository
  <Ctrl-R>                Refresh repository statuses (local scan)
  <Ctrl-S>                Sync (pull & push) all repositories
  <Ctrl-U>                Fetch upstream for all repositories
  <Ctrl-V>                Toggle secondary diff preview (fzf 0.77+)
  <Ctrl-F>                Toggle diff stats / full diff in preview2 (fzf 0.77+)
  <Ctrl-X>                Temporarily hide repository from list (fzf 0.77+)
  <Ctrl-Z>                Restore hidden repositories (fzf 0.77+)
  <Click Header>          Scope search to clicked column (fzf 0.52+)
  <Esc> / <Ctrl-C>        Exit repowatch
EOF
}

check_command() {
    if ! command -v "$1" &>/dev/null; then
        echo -e "${RED}Error:${NC} Required command '$1' is not installed or not in PATH."
        exit 1
    fi
}

check_dependencies() {
    check_command git
    check_command fzf
    local vtool="${CONFIG_VIEW_TOOL%% *}"
    if [ -n "$vtool" ] && ! command -v "$vtool" &>/dev/null; then
        echo -e "${YELLOW}Warning:${NC} Configured view_tool '$vtool' not found in PATH." >&2
    fi
}

is_git_repo() {
    [ -d "$1/.git" ] || [ -f "$1/.git" ]
}

open_view_tool() {
    local repo_dir="$1"
    local tool="${CONFIG_VIEW_TOOL:-lazygit}"
    (
        cd "$repo_dir" || exit 1
        case "$tool" in
        lazygit) lazygit -p "$repo_dir" 2>/dev/null || lazygit ;;
        gitui)   gitui -d "$repo_dir" 2>/dev/null || gitui ;;
        tig)     tig ;;
        *)       eval "$tool" ;;
        esac
    ) || true
}

open_session_tool() {
    local repo_dir="$1"
    local tool="${CONFIG_SESSION_TOOL:-tea}"

    if [ -n "$tool" ] && command -v "$tool" &>/dev/null; then
        "$tool" "$repo_dir"
    elif command -v tea &>/dev/null; then
        tea "$repo_dir"
    elif [ -n "$TMUX" ]; then
        local sname
        sname="$(basename "$repo_dir" | tr ' .:' '_')"
        tmux new-session -d -s "$sname" -c "$repo_dir" 2>/dev/null || true
        tmux switch-client -t "$sname"
    elif command -v tmux &>/dev/null; then
        local sname
        sname="$(basename "$repo_dir" | tr ' .:' '_')"
        tmux new-session -A -s "$sname" -c "$repo_dir"
    else
        echo -e "${RED}Error:${NC} Neither session tool '$tool' nor tmux found in PATH." >&2
        sleep 1
    fi
}

format_relative_date() {
    local d="$1"
    d="${d% ago}"
    case "$d" in
    *second*)
        printf -v "$2" "%ss" "${d%% second*}"
        ;;
    *minute*)
        printf -v "$2" "%sm" "${d%% minute*}"
        ;;
    *hour*)
        printf -v "$2" "%sh" "${d%% hour*}"
        ;;
    *day*)
        printf -v "$2" "%sd" "${d%% day*}"
        ;;
    *week*)
        printf -v "$2" "%sw" "${d%% week*}"
        ;;
    *month*)
        if [[ "$d" =~ ([0-9]+)\ year.*,\ ([0-9]+)\ month ]]; then
            printf -v "$2" "%sy %smo" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        else
            printf -v "$2" "%smo" "${d%% month*}"
        fi
        ;;
    *year*)
        printf -v "$2" "%sy" "${d%% year*}"
        ;;
    *)
        printf -v "$2" "%s" "$d"
        ;;
    esac
}

# Fast git status probe for a single repository
get_repo_summary() {
    local repo_dir="$1"
    local dirty_filter="${2:-false}"
    local repo_name="${repo_dir##*/}"

    is_git_repo "$repo_dir" || return 0

    # Read porcelain v2 status and branch info in a single git execution
    local porcelain_out
    porcelain_out="$(git -c gc.auto=0 --no-optional-locks -C "$repo_dir" status --porcelain=v2 --branch 2>/dev/null || true)"

    if [ -z "$porcelain_out" ]; then
        if [ "$dirty_filter" = "true" ]; then
            return 0
        fi
        local empty_pad=$((CONFIG_STATUS_WIDTH - 3))
        ((empty_pad < 0)) && empty_pad=0
        local empty_spaces=""
        [ $empty_pad -gt 0 ] && printf -v empty_spaces "%*s" "$empty_pad" ""
        local status_col="${GREEN}${CONFIG_ICON_CLEAN}${NC} ${DIM}-${empty_spaces}${NC}"

        local repo_pad branch_pad date_pad commit_pad
        local repo_display="${repo_name//│/|}"
        printf -v repo_pad "%-${CONFIG_REPO_WIDTH}.${CONFIG_REPO_WIDTH}s" "$repo_display"
        local repo_col="${BOLD}${repo_pad}${NC}"
        printf -v branch_pad "%-${CONFIG_BRANCH_WIDTH}.${CONFIG_BRANCH_WIDTH}s" "(empty)"
        local branch_col="${DIM}${branch_pad}${NC}"
        printf -v date_pad "%-${CONFIG_DATE_WIDTH}.${CONFIG_DATE_WIDTH}s" "never"
        local date_col="${DIM}${date_pad}${NC}"
        printf -v commit_pad "%-${CONFIG_COMMIT_WIDTH}.${CONFIG_COMMIT_WIDTH}s" "No commits yet"
        local commit_col="${DIM}${commit_pad}${NC}"

        echo -e "1\t0\t${repo_col} ${SEP} ${status_col} ${SEP} ${branch_col} ${SEP} ${date_col} ${SEP} ${commit_col}\t${repo_dir}"
        return 0
    fi

    local branch="unknown"
    local ahead=0
    local behind=0
    local staged=0
    local unstaged=0
    local untracked=0
    local conflicted=0

    while IFS= read -r line; do
        case "$line" in
        \#\ branch.head\ *)
            branch="${line### branch.head }"
            ;;
        \#\ branch.ab\ *)
            local ab="${line### branch.ab }"
            ahead="${ab%% -*}"
            ahead="${ahead#+}"
            behind="${ab##* -}"
            ;;
        1\ ??\ * | 2\ ??\ *)
            local xy="${line:2:2}"
            local x="${xy:0:1}"
            local y="${xy:1:1}"
            [[ "$x" != "." && "$x" != " " ]] && ((staged++)) || true
            [[ "$y" != "." && "$y" != " " ]] && ((unstaged++)) || true
            ;;
        u\ *)
            ((conflicted++)) || true
            ;;
        \?\ *)
            ((untracked++)) || true
            ;;
        esac
    done <<<"$porcelain_out"

    local is_dirty=0
    if ((staged > 0 || unstaged > 0 || untracked > 0 || conflicted > 0)); then
        is_dirty=1
    fi

    # Filter out clean repos if dirty_filter is set
    if [ "$dirty_filter" = "true" ] && ((is_dirty == 0 && ahead == 0 && behind == 0)); then
        return 0
    fi

    # 1. Status column (Status Icon + Sync + Local changes)
    local sort_key=1
    local badge=""
    if ((is_dirty == 1 || ahead > 0 || behind > 0)); then
        sort_key=0
        badge="${RED}${BOLD}${CONFIG_ICON_DIRTY}${NC} "
    else
        badge="${GREEN}${CONFIG_ICON_CLEAN}${NC} "
    fi

    local c_parts=""
    local c_plain=""

    if ((ahead > 0 && behind > 0)); then
        c_parts="${PURPLE}${CONFIG_ICON_AHEAD}${ahead}${CONFIG_ICON_BEHIND}${behind}${NC}"
        c_plain="${CONFIG_ICON_AHEAD}${ahead}${CONFIG_ICON_BEHIND}${behind}"
    elif ((ahead > 0)); then
        c_parts="${CYAN}${CONFIG_ICON_AHEAD}${ahead}${NC}"
        c_plain="${CONFIG_ICON_AHEAD}${ahead}"
    elif ((behind > 0)); then
        c_parts="${YELLOW}${CONFIG_ICON_BEHIND}${behind}${NC}"
        c_plain="${CONFIG_ICON_BEHIND}${behind}"
    fi

    if ((staged > 0)); then
        [ -n "$c_parts" ] && c_parts="${c_parts} " && c_plain="${c_plain} "
        c_parts="${c_parts}${GREEN}+${staged}${NC}"
        c_plain="${c_plain}+${staged}"
    fi
    if ((unstaged > 0)); then
        [ -n "$c_parts" ] && c_parts="${c_parts} " && c_plain="${c_plain} "
        c_parts="${c_parts}${YELLOW}~${unstaged}${NC}"
        c_plain="${c_plain}~${unstaged}"
    fi
    if ((untracked > 0)); then
        [ -n "$c_parts" ] && c_parts="${c_parts} " && c_plain="${c_plain} "
        c_parts="${c_parts}${BLUE}?${untracked}${NC}"
        c_plain="${c_plain}?${untracked}"
    fi
    if ((conflicted > 0)); then
        [ -n "$c_parts" ] && c_parts="${c_parts} " && c_plain="${c_plain} "
        c_parts="${c_parts}${RED}!${conflicted}${NC}"
        c_plain="${c_plain}!${conflicted}"
    fi

    if [ -z "$c_plain" ]; then
        c_parts="${DIM}-${NC}"
        c_plain="-"
    fi

    local full_plain="X ${c_plain}"
    local chg_pad=$((CONFIG_STATUS_WIDTH - ${#full_plain}))
    ((chg_pad < 0)) && chg_pad=0
    local chg_spaces=""
    [ $chg_pad -gt 0 ] && printf -v chg_spaces "%*s" "$chg_pad" ""
    local status_col="${badge}${c_parts}${chg_spaces}"

    # 2. Repo name column
    local repo_display="${repo_name//│/|}"
    local repo_pad
    printf -v repo_pad "%-${CONFIG_REPO_WIDTH}.${CONFIG_REPO_WIDTH}s" "$repo_display"
    local repo_col="${BOLD}${repo_pad}${NC}"

    # 3. Branch column
    local branch_display="${branch//│/|}"
    local branch_pad
    printf -v branch_pad "%-${CONFIG_BRANCH_WIDTH}.${CONFIG_BRANCH_WIDTH}s" "$branch_display"
    local branch_col="${CYAN}${branch_pad}${NC}"
    [[ "$branch" == "(detached)" || "$branch" == "HEAD" ]] && branch_col="${YELLOW}${branch_pad}${NC}"

    # 4. Date & Commit message separated
    local log_raw
    log_raw="$(git -c gc.auto=0 --no-optional-locks -C "$repo_dir" log -1 --no-patch --format="%ct%x09%cr%x09%s" 2>/dev/null || echo "0	never	No commits")"
    local commit_time="${log_raw%%	*}"
    local log_rest="${log_raw#*	}"
    local date_raw="${log_rest%%	*}"
    local commit_subj="${log_rest#*	}"
    local date_clean
    format_relative_date "$date_raw" date_clean

    local date_pad commit_pad
    printf -v date_pad "%-${CONFIG_DATE_WIDTH}.${CONFIG_DATE_WIDTH}s" "$date_clean"
    local date_col="${DIM}${date_pad}${NC}"

    local commit_display="${commit_subj//│/|}"
    printf -v commit_pad "%-${CONFIG_COMMIT_WIDTH}.${CONFIG_COMMIT_WIDTH}s" "$commit_display"
    local commit_col="${commit_pad}"

    # Aligned output with vertical column separators
    echo -e "${sort_key}\t${commit_time}\t${repo_col} ${SEP} ${status_col} ${SEP} ${branch_col} ${SEP} ${date_col} ${SEP} ${commit_col}\t${repo_dir}"
    return 0
}

# Find all git repository directories under target_dir
find_repo_dirs() {
    local target_dir="$1"
    local recursive="$2"
    local -n _out_dirs="$3"
    local max_depth="${4:-$CONFIG_MAX_DEPTH}"
    local dir git_entry
    _out_dirs=()

    if [ "$recursive" = "true" ]; then
        while IFS= read -r git_entry; do
            [ -n "$git_entry" ] && _out_dirs+=("$(dirname "$git_entry")")
        done < <(find "$target_dir" -maxdepth "$max_depth" -name ".git" -prune -print 2>/dev/null | sort)
    else
        if is_git_repo "$target_dir"; then
            _out_dirs+=("${target_dir%/}")
        fi
        for dir in "$target_dir"/*/; do
            [ -d "$dir" ] || continue
            if is_git_repo "$dir"; then
                _out_dirs+=("${dir%/}")
            fi
        done

        # If non-recursive scan found no git repositories (e.g. target_dir is a collection
        # like ~/Projects where repos are nested under namespaces/groups), fall back to
        # scanning up to max_depth so repos are discovered
        if [ ${#_out_dirs[@]} -eq 0 ]; then
            while IFS= read -r git_entry; do
                [ -n "$git_entry" ] && _out_dirs+=("$(dirname "$git_entry")")
            done < <(find "$target_dir" -maxdepth "$max_depth" -name ".git" -prune -print 2>/dev/null | sort)
        fi
    fi

    # Deduplicate entries if any
    if [ ${#_out_dirs[@]} -gt 0 ]; then
        readarray -t _out_dirs < <(printf '%s\n' "${_out_dirs[@]}" | sort -u)
    fi

    return 0
}

# Scan directory for git repositories with pinned headers for fzf
scan_repos() {
    local target_dir="$1"
    local recursive="$2"
    local dirty_filter="${3:-false}"
    local max_depth="${4:-$CONFIG_MAX_DEPTH}"
    local header_mode="${5:-full}"
    local repo_dirs=()

    local h_repo h_status h_branch h_date h_commit
    printf -v h_repo "%-*s" "$CONFIG_REPO_WIDTH" "Repository"
    printf -v h_status "%-*s" "$CONFIG_STATUS_WIDTH" "Status"
    printf -v h_branch "%-*s" "$CONFIG_BRANCH_WIDTH" "Branch"
    printf -v h_date "%-*s" "$CONFIG_DATE_WIDTH" "Updated"
    printf -v h_commit "%-*s" "$CONFIG_COMMIT_WIDTH" "Last Commit"
    local header="${BOLD}${h_repo}${NC} ${SEP} ${BOLD}${h_status}${NC} ${SEP} ${BOLD}${h_branch}${NC} ${SEP} ${BOLD}${h_date}${NC} ${SEP} ${BOLD}${h_commit}${NC}"

    case "$header_mode" in
    inline)
        # Single pinned column header for fzf 0.63+ (--header-lines=1 + --footer)
        echo -e "${header}\t"
        ;;
    compact)
        # Keybindings + column header for fzf 0.59-0.62 (--header-lines=2)
        local keybindings="${DIM}󰌑 ${CONFIG_ICON_VIEW} · ^t ${CONFIG_ICON_SESSION} · ^d ${CONFIG_ICON_DIRTY} · ^e ${CONFIG_ICON_EDIT} · ^g ${CONFIG_ICON_WEB} · ^o ${CONFIG_ICON_SHELL} · ^r ${CONFIG_ICON_REFRESH} · ^s ${CONFIG_ICON_SYNC} · ^u ${CONFIG_ICON_UPSTREAM} ${NC}"
        echo -e "${keybindings}\t"
        echo -e "${header}\t"
        ;;
    *)
        # Full 3-line header for older fzf and external callers (e.g. tmux-tea)
        local keybindings="${DIM}󰌑 ${CONFIG_ICON_VIEW} · ^t ${CONFIG_ICON_SESSION} · ^d ${CONFIG_ICON_DIRTY} · ^e ${CONFIG_ICON_EDIT} · ^g ${CONFIG_ICON_WEB} · ^o ${CONFIG_ICON_SHELL} · ^r ${CONFIG_ICON_REFRESH} · ^s ${CONFIG_ICON_SYNC} · ^u ${CONFIG_ICON_UPSTREAM} ${NC}"

        local d_repo d_status d_branch d_date d_commit
        printf -v d_repo "%*s" $((CONFIG_REPO_WIDTH + 1)) ""
        printf -v d_status "%*s" $((CONFIG_STATUS_WIDTH + 2)) ""
        printf -v d_branch "%*s" $((CONFIG_BRANCH_WIDTH + 2)) ""
        printf -v d_date "%*s" $((CONFIG_DATE_WIDTH + 2)) ""
        printf -v d_commit "%*s" "$CONFIG_COMMIT_WIDTH" ""
        local CROSS="${DIM}┼${NC}"
        local divider="${DIM}${d_repo// /─}${NC}${CROSS}${DIM}${d_status// /─}${NC}${CROSS}${DIM}${d_branch// /─}${NC}${CROSS}${DIM}${d_date// /─}${NC}${CROSS}${DIM}${d_commit// /─}${NC}"

        echo -e "${keybindings}\t"
        echo -e "${header}\t"
        echo -e "${divider}\t"
        ;;
    esac

    find_repo_dirs "$target_dir" "$recursive" repo_dirs "$max_depth"

    if [ ${#repo_dirs[@]} -eq 0 ]; then
        local empty_pad
        printf -v empty_pad "%-*s" "$CONFIG_REPO_WIDTH" "No git repositories found"
        echo -e "${DIM}${empty_pad}${NC} ${SEP} ${DIM}-${NC} ${SEP} ${DIM}-${NC} ${SEP} ${DIM}-${NC} ${SEP} ${DIM}No Git repos found in ${target_dir//│/|}${NC}\t"
        return 0
    fi

    export -f get_repo_summary format_relative_date is_git_repo
    export RED GREEN YELLOW BLUE PURPLE CYAN BOLD DIM NC SEP
    export CONFIG_REPO_WIDTH CONFIG_STATUS_WIDTH CONFIG_BRANCH_WIDTH CONFIG_DATE_WIDTH CONFIG_COMMIT_WIDTH
    export CONFIG_ICON_CLEAN CONFIG_ICON_DIRTY CONFIG_ICON_AHEAD CONFIG_ICON_BEHIND CONFIG_ICON_SESSION

    local rows
    rows="$(printf "%s\0" "${repo_dirs[@]}" | xargs -0 -P "$CONFIG_PARALLEL_JOBS" -I {} bash -c 'get_repo_summary "$@"' _ {} "$dirty_filter" | sort -k1,1n -k2,2nr | cut -f3-)"

    if [ -z "$rows" ] && [ "$dirty_filter" = "true" ]; then
        local clean_pad
        printf -v clean_pad "%-*s" "$CONFIG_REPO_WIDTH" "All repositories clean"
        echo -e "${GREEN}${CONFIG_ICON_CLEAN}${NC} ${DIM}${clean_pad:2}${NC} ${SEP} ${GREEN}clean${NC}      ${SEP} ${DIM}-${NC}          ${SEP} ${DIM}-${NC}       ${SEP} ${DIM}Press Ctrl-D to show all repos${NC}\t"
        return 0
    fi

    if [ -n "$rows" ]; then
        printf '%s\n' "$rows"
    fi
}

# Fetch upstream tracking branches across all repositories, then scan
fetch_repos() {
    local target_dir="$1"
    local recursive="$2"
    local dirty_filter="${3:-false}"
    local max_depth="${4:-$CONFIG_MAX_DEPTH}"
    local header_mode="${5:-full}"
    local repo_dirs=()

    find_repo_dirs "$target_dir" "$recursive" repo_dirs "$max_depth"

    if [ ${#repo_dirs[@]} -gt 0 ]; then
        printf "%s\0" "${repo_dirs[@]}" | xargs -0 -P "$CONFIG_PARALLEL_JOBS" -I {} git -C "{}" fetch --prune -q 2>/dev/null || true
    fi

    scan_repos "$target_dir" "$recursive" "$dirty_filter" "$max_depth" "$header_mode"
}

# Helper to sync (pull & push) a single repository
sync_single_repo() {
    local repo_dir="$1"
    is_git_repo "$repo_dir" || return 0

    # 1. Fetch latest upstream
    git -c gc.auto=0 --no-optional-locks -C "$repo_dir" fetch --prune -q 2>/dev/null || true

    # 2. Check tracking branch and status
    if git -c gc.auto=0 --no-optional-locks -C "$repo_dir" rev-parse --abbrev-ref '@{u}' &>/dev/null; then
        local status_out
        status_out="$(git -c gc.auto=0 --no-optional-locks -C "$repo_dir" status --porcelain=v2 --branch 2>/dev/null || true)"

        local ahead=0
        local behind=0
        local is_dirty=0

        while IFS= read -r line; do
            case "$line" in
            \#\ branch.ab\ *)
                local ab="${line### branch.ab }"
                ahead="${ab%% -*}"
                ahead="${ahead#+}"
                behind="${ab##* -}"
                ;;
            1\ * | 2\ * | u\ * | \?\ *)
                is_dirty=1
                ;;
            esac
        done <<< "$status_out"

        # Safe Pull: Only fast-forward if behind and worktree is not dirty
        if (( behind > 0 && is_dirty == 0 )); then
            git -c gc.auto=0 --no-optional-locks -C "$repo_dir" pull --ff-only -q 2>/dev/null || true
        fi

        # Push: If ahead of remote
        if (( ahead > 0 )); then
            git -c gc.auto=0 --no-optional-locks -C "$repo_dir" push -q 2>/dev/null || true
        fi
    fi
    return 0
}

# Full batch sync: Pull upstream changes and push local commits across all repositories
sync_repos() {
    local target_dir="$1"
    local recursive="$2"
    local dirty_filter="${3:-false}"
    local max_depth="${4:-$CONFIG_MAX_DEPTH}"
    local header_mode="${5:-full}"
    local repo_dirs=()

    find_repo_dirs "$target_dir" "$recursive" repo_dirs "$max_depth"

    if [ ${#repo_dirs[@]} -gt 0 ]; then
        export -f sync_single_repo is_git_repo
        printf "%s\0" "${repo_dirs[@]}" | xargs -0 -P "$CONFIG_PARALLEL_JOBS" -I {} bash -c 'sync_single_repo "$@"' _ {} 2>/dev/null || true
    fi

    scan_repos "$target_dir" "$recursive" "$dirty_filter" "$max_depth" "$header_mode"
}

read_dirty_state() {
    local state_dir="$1"
    if [ -n "$state_dir" ] && [ -f "$state_dir/dirty" ]; then
        cat "$state_dir/dirty"
    else
        echo "false"
    fi
}

read_diff_mode() {
    local state_dir="$1"
    if [ -n "$state_dir" ] && [ -f "$state_dir/diff_mode" ]; then
        cat "$state_dir/diff_mode"
    else
        echo "stat"
    fi
}

format_list_label() {
    local base_name="$1"
    local state_dir="$2"
    local dirty scope_raw scope_name=""
    dirty="$(read_dirty_state "$state_dir")"
    scope_raw="${FZF_NTH:-}"

    case "$scope_raw" in
    1) scope_name="repo" ;;
    2) scope_name="status" ;;
    3) scope_name="branch" ;;
    4) scope_name="updated" ;;
    5) scope_name="commit" ;;
    esac

    local label="  ${base_name}"
    [ "$dirty" = "true" ] && label="${label} · ${CONFIG_ICON_DIRTY} dirty"
    [ -n "$scope_name" ] && label="${label} · ${scope_name}"
    echo "${label} "
}

format_preview_label() {
    local which="$1"
    local repo_dir="$2"
    local state_dir="$3"

    if [ "$which" = "diff" ]; then
        local mode="stat"
        [ -n "$state_dir" ] && mode="$(read_diff_mode "$state_dir")"
        if [ "$mode" = "full" ]; then
            echo " ${CONFIG_ICON_DIRTY} Full Diff "
        else
            echo " ${CONFIG_ICON_DIRTY} Changes "
        fi
        return 0
    fi

    if [ -n "$repo_dir" ]; then
        echo " 󰊢 $(basename "$repo_dir") · Status "
    else
        echo " 󰊢 Status "
    fi
}

resolve_header_nth() {
    local word="${FZF_CLICK_HEADER_WORD:-}"
    local current="${FZF_NTH:-}"
    local target=""

    case "${word,,}" in
    repository | repo) target="1" ;;
    status)            target="2" ;;
    branch)            target="3" ;;
    updated | date)    target="4" ;;
    last | commit)     target="5" ;;
    *)
        case "${FZF_CLICK_HEADER_NTH:-}" in
        1 | 2 | 3 | 4 | 5) target="$FZF_CLICK_HEADER_NTH" ;;
        esac
        ;;
    esac

    if [ -z "$target" ] || [ "$current" = "$target" ]; then
        echo "1..5"
    else
        echo "$target"
    fi
}

# Preview helper: repo header, status, unpushed commits, and recent commits
preview_repo_status() {
    local repo_dir="$1"
    [ -z "$repo_dir" ] || [ ! -d "$repo_dir" ] && exit 0

    local width="${FZF_PREVIEW_COLUMNS:-80}"
    local rule
    printf -v rule '%*s' "$width" ''
    rule="${rule// /─}"

    echo -e "${BOLD}${CYAN} Repository:${NC} ${BOLD}$repo_dir${NC}"

    local remote_url
    remote_url="$(git -C "$repo_dir" remote get-url origin 2>/dev/null || echo "No remote")"
    echo -e "${DIM}󰖟 Remote:${NC}     $remote_url"
    echo -e "${DIM}$rule${NC}"

    echo -e "${BOLD}${YELLOW}󰊢 Git Status:${NC}"
    git -c color.status=always --no-optional-locks -C "$repo_dir" status -sb 2>&1 || true
    echo

    local unpushed_count
    unpushed_count="$(git -c gc.auto=0 --no-optional-locks -C "$repo_dir" rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)"
    if ((unpushed_count > 0)); then
        echo -e "${DIM}$rule${NC}"
        echo -e "${BOLD}${CYAN} Unpushed Commits (${unpushed_count}):${NC}"
        git -c color.ui=always --no-optional-locks -C "$repo_dir" log -n 5 --graph --pretty=format:'%C(yellow)%h%Creset %C(cyan)%cr%Creset %s' '@{u}..HEAD' 2>&1 || true
        echo
        if ((unpushed_count > 5)); then
            echo -e "${DIM}... and $((unpushed_count - 5)) more unpushed commits${NC}\n"
        fi
    fi

    echo -e "${DIM}$rule${NC}"
    echo -e "${BOLD}${PURPLE}󰜘 Recent Commits:${NC}"
    git -c color.ui=always --no-optional-locks -C "$repo_dir" log -n 5 --graph --pretty=format:'%C(yellow)%h%Creset %C(cyan)%cr%Creset %s %C(green)(%an)%Creset' 2>&1 || true
    echo
}

# Preview helper: staged/unstaged diff stats (used in --preview2 by default)
preview_repo_diff() {
    local repo_dir="$1"
    [ -z "$repo_dir" ] || [ ! -d "$repo_dir" ] && exit 0

    local width="${FZF_PREVIEW2_COLUMNS:-${FZF_PREVIEW_COLUMNS:-80}}"
    local stat_width=$((width > 10 ? width - 4 : 50))

    local diff_stat
    diff_stat="$(git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --stat="$stat_width" 2>&1 || true)"
    local cached_stat
    cached_stat="$(git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --cached --stat="$stat_width" 2>&1 || true)"
    local untracked
    untracked="$(git -c gc.auto=0 --no-optional-locks -C "$repo_dir" ls-files --others --exclude-standard 2>/dev/null || true)"

    if [ -z "$diff_stat" ] && [ -z "$cached_stat" ] && [ -z "$untracked" ]; then
        echo -e "${GREEN}${CONFIG_ICON_CLEAN} Clean working tree${NC}"
        echo -e "${DIM}Press Ctrl-F to toggle full diff view${NC}"
        return 0
    fi

    [ -n "$cached_stat" ] && echo -e "${GREEN} Staged:${NC}\n$cached_stat"
    [ -n "$cached_stat" ] && [ -n "$diff_stat" ] && echo
    [ -n "$diff_stat" ] && echo -e "${YELLOW} Unstaged:${NC}\n$diff_stat"

    if [ -n "$untracked" ]; then
        { [ -n "$cached_stat" ] || [ -n "$diff_stat" ]; } && echo
        local ucount
        ucount="$(printf '%s\n' "$untracked" | wc -l | tr -d ' ')"
        echo -e "${BLUE}? Untracked (${ucount}):${NC}"
        printf '%s\n' "$untracked" | head -n 10
        if ((ucount > 10)); then
            echo -e "${DIM}... and $((ucount - 10)) more${NC}"
        fi
    fi
}

# Preview helper: full diff (uses delta if available, otherwise git diff --color=always)
preview_repo_diff_full() {
    local repo_dir="$1"
    [ -z "$repo_dir" ] || [ ! -d "$repo_dir" ] && exit 0

    local width="${FZF_PREVIEW2_COLUMNS:-${FZF_PREVIEW_COLUMNS:-80}}"
    local max_lines=400
    local has_staged=false has_unstaged=false
    git -c gc.auto=0 --no-optional-locks -C "$repo_dir" diff --no-ext-diff --cached --quiet 2>/dev/null || has_staged=true
    git -c gc.auto=0 --no-optional-locks -C "$repo_dir" diff --no-ext-diff --quiet 2>/dev/null || has_unstaged=true

    if [ "$has_staged" = false ] && [ "$has_unstaged" = false ]; then
        preview_repo_diff "$repo_dir"
        return 0
    fi

    local use_delta=false
    command -v delta &>/dev/null && use_delta=true

    if [ "$has_staged" = true ]; then
        echo -e "${GREEN} Staged Diff:${NC}"
        if [ "$use_delta" = true ]; then
            git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --cached --color=always 2>/dev/null | head -n "$max_lines" | delta --paging=never --width="$width" 2>/dev/null || true
        else
            git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --cached --color=always 2>/dev/null | head -n "$max_lines" || true
        fi
    fi

    if [ "$has_unstaged" = true ]; then
        [ "$has_staged" = true ] && echo
        echo -e "${YELLOW} Unstaged Diff:${NC}"
        if [ "$use_delta" = true ]; then
            git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --color=always 2>/dev/null | head -n "$max_lines" | delta --paging=never --width="$width" 2>/dev/null || true
        else
            git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --color=always 2>/dev/null | head -n "$max_lines" || true
        fi
    fi
}

# Combined preview command for fzf < 0.77 and external callers (e.g. tmux-tea)
preview_repo() {
    local repo_dir="$1"
    [ -z "$repo_dir" ] || [ ! -d "$repo_dir" ] && exit 0

    local width="${FZF_PREVIEW_COLUMNS:-80}"
    local rule
    printf -v rule '%*s' "$width" ''
    rule="${rule// /─}"

    preview_repo_status "$repo_dir"

    local stat_width=$((width > 10 ? width - 4 : 50))
    local diff_stat
    diff_stat="$(git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --stat="$stat_width" 2>&1 || true)"
    local cached_stat
    cached_stat="$(git -c color.ui=always --no-optional-locks -C "$repo_dir" diff --no-ext-diff --cached --stat="$stat_width" 2>&1 || true)"

    if [ -n "$diff_stat" ] || [ -n "$cached_stat" ]; then
        echo -e "${DIM}$rule${NC}"
        echo -e "${BOLD}${RED} Changes Summary:${NC}"
        [ -n "$cached_stat" ] && echo -e "${GREEN} Staged:${NC}\n$cached_stat"
        [ -n "$diff_stat" ] && echo -e "${YELLOW} Unstaged:${NC}\n$diff_stat"
    fi
}

open_in_browser() {
    local repo_dir="$1"
    local remote_url
    remote_url="$(git -C "$repo_dir" remote get-url origin 2>/dev/null || true)"
    if [ -z "$remote_url" ]; then
        return 0
    fi

    local web_url="$remote_url"
    if [[ "$remote_url" =~ ^git@([^:]+):(.*)$ ]]; then
        local host="${BASH_REMATCH[1]}"
        local path="${BASH_REMATCH[2]}"
        path="${path%.git}"
        web_url="https://${host}/${path}"
    elif [[ "$remote_url" =~ ^https?:// ]]; then
        web_url="${remote_url%.git}"
    fi

    if command -v xdg-open &>/dev/null; then
        xdg-open "$web_url" &>/dev/null &
    elif command -v open &>/dev/null; then
        open "$web_url" &>/dev/null &
    fi
    return 0
}

main() {
    load_config

    local target_dir=""
    local dirty_only="${CONFIG_DIRTY_ONLY:-false}"
    local recursive="${CONFIG_RECURSIVE:-false}"
    local max_depth="${CONFIG_MAX_DEPTH:-3}"
    local overview=false
    local session_mode=false

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
        -h | --help)
            display_help
            exit 0
            ;;
        -v | --version)
            echo "repowatch v$VERSION"
            exit 0
            ;;
        -i | --init-config)
            init_config
            exit 0
            ;;
        -d | --dirty)
            dirty_only=true
            shift
            ;;
        -s | --session)
            session_mode=true
            shift
            ;;
        -r | --recursive)
            recursive=true
            if [[ $# -gt 1 && "$2" =~ ^[0-9]+$ ]]; then
                max_depth="$2"
                CONFIG_MAX_DEPTH="$2"
                shift 2
            else
                shift
            fi
            ;;
        --recursive=*)
            recursive=true
            local val="${1#*=}"
            if [[ "$val" =~ ^[0-9]+$ ]]; then
                max_depth="$val"
                CONFIG_MAX_DEPTH="$val"
            fi
            shift
            ;;
        -o | --overview)
            overview=true
            shift
            ;;
        --preview-helper)
            preview_repo "$2"
            exit 0
            ;;
        --preview-status)
            preview_repo_status "$2"
            exit 0
            ;;
        --preview-diff)
            preview_repo_diff "$2"
            exit 0
            ;;
        --preview-diff-full)
            preview_repo_diff_full "$2"
            exit 0
            ;;
        --scan-helper)
            scan_repos "$2" "${3:-false}" "${4:-false}" "${5:-$CONFIG_MAX_DEPTH}" "${6:-full}"
            exit 0
            ;;
        --fetch-helper)
            fetch_repos "$2" "${3:-false}" "${4:-false}" "${5:-$CONFIG_MAX_DEPTH}" "${6:-full}"
            exit 0
            ;;
        --sync-helper)
            sync_repos "$2" "${3:-false}" "${4:-false}" "${5:-$CONFIG_MAX_DEPTH}" "${6:-full}"
            exit 0
            ;;
        --scan-state)
            scan_repos "$2" "${3:-false}" "$(read_dirty_state "$4")" "${5:-$CONFIG_MAX_DEPTH}" "${6:-full}"
            exit 0
            ;;
        --fetch-state)
            fetch_repos "$2" "${3:-false}" "$(read_dirty_state "$4")" "${5:-$CONFIG_MAX_DEPTH}" "${6:-full}"
            exit 0
            ;;
        --sync-state)
            sync_repos "$2" "${3:-false}" "$(read_dirty_state "$4")" "${5:-$CONFIG_MAX_DEPTH}" "${6:-full}"
            exit 0
            ;;
        --toggle-dirty-helper)
            if [ -n "$2" ]; then
                if [ "$(read_dirty_state "$2")" = "true" ]; then
                    echo "false" >"$2/dirty"
                else
                    echo "true" >"$2/dirty"
                fi
            fi
            exit 0
            ;;
        --toggle-diff-helper)
            local _sd="$2"
            local _pf="${3:-6}"
            local _qscript
            printf -v _qscript '%q' "$SCRIPT_PATH"
            if [ "$(read_diff_mode "$_sd")" = "full" ]; then
                echo "stat" >"$_sd/diff_mode"
                printf 'change-preview2(%s --preview-diff {%s})+change-preview2-label( %s Changes )\n' "$_qscript" "$_pf" "$CONFIG_ICON_DIRTY"
            else
                echo "full" >"$_sd/diff_mode"
                printf 'change-preview2(%s --preview-diff-full {%s})+change-preview2-label( %s Full Diff )\n' "$_qscript" "$_pf" "$CONFIG_ICON_DIRTY"
            fi
            exit 0
            ;;
        --auto-refresh-helper)
            local _idle="${FZF_IDLE_TIME:-0}"
            _idle="${_idle%.*}"
            if [[ "$_idle" =~ ^[0-9]+$ ]] && ((_idle >= 10)); then
                local _qs _qd _qr _qsd _qm _qh
                printf -v _qs '%q' "$SCRIPT_PATH"
                printf -v _qd '%q' "$2"
                printf -v _qr '%q' "${3:-false}"
                printf -v _qsd '%q' "$4"
                printf -v _qm '%q' "${5:-$CONFIG_MAX_DEPTH}"
                printf -v _qh '%q' "${6:-full}"
                printf 'reload(%s --scan-state %s %s %s %s %s)\n' "$_qs" "$_qd" "$_qr" "$_qsd" "$_qm" "$_qh"
            fi
            exit 0
            ;;
        --list-label-helper)
            format_list_label "$2" "$3"
            exit 0
            ;;
        --preview-label-helper)
            format_preview_label "$2" "${3:-}" "${4:-}"
            exit 0
            ;;
        --info-helper)
            local _dirty _scope="" _info
            _dirty="$(read_dirty_state "$2")"
            local _ri="${3:-0}"
            case "${FZF_NTH:-}" in
            1) _scope="repo" ;;
            2) _scope="status" ;;
            3) _scope="branch" ;;
            4) _scope="updated" ;;
            5) _scope="commit" ;;
            esac
            _info="${FZF_MATCH_COUNT:-0}/${FZF_TOTAL_COUNT:-0} repos"
            [ "$_dirty" = "true" ] && _info="${_info} · dirty"
            [ -n "$_scope" ] && _info="${_info} · ${_scope}"
            if [[ "$_ri" =~ ^[0-9]+$ ]] && ((_ri > 0)); then
                _info="${_info} · auto ${_ri}s"
            fi
            echo "$_info"
            exit 0
            ;;
        --header-nth-helper)
            resolve_header_nth
            exit 0
            ;;
        --browser-helper)
            open_in_browser "$2"
            exit 0
            ;;
        -*)
            echo -e "${RED}Unknown option:${NC} $1" >&2
            display_help
            exit 1
            ;;
        *)
            if [ -z "$target_dir" ]; then
                target_dir="$1"
            fi
            shift
            ;;
        esac
    done

    check_dependencies

    target_dir="${target_dir:-$PWD}"
    target_dir="$(readlink -f "$target_dir")"

    if [ ! -d "$target_dir" ]; then
        echo -e "${RED}Error:${NC} Directory '$target_dir' does not exist." >&2
        exit 1
    fi

    # 1. Single Git Repo Mode: If target is already inside a git work tree, open view_tool directly
    if [ "$overview" != "true" ] && [ "$dirty_only" != "true" ] && [ "$recursive" != "true" ] && git -C "$target_dir" rev-parse --is-inside-work-tree &>/dev/null; then
        local git_root
        git_root="$(git -C "$target_dir" rev-parse --show-toplevel)"
        if [ "$session_mode" = "true" ]; then
            open_session_tool "$git_root"
        else
            open_view_tool "$git_root"
        fi
        exit 0
    fi

    # 2. Multi-Repo Mode: Interactive Dashboard
    detect_fzf_version

    local editor_cmd="${CONFIG_EDIT_TOOL:-${EDITOR:-nvim}}"
    command -v "$editor_cmd" &>/dev/null || editor_cmd="vim"
    command -v "$editor_cmd" &>/dev/null || editor_cmd="nano"

    local state_dir
    state_dir="$(mktemp -d "${TMPDIR:-/tmp}/repowatch.XXXXXX")"
    local q_state
    printf -v q_state '%q' "$state_dir"
    # shellcheck disable=SC2064
    trap "rm -rf $q_state" EXIT INT TERM HUP
    printf '%s\n' "$dirty_only" >"$state_dir/dirty"
    echo "stat" >"$state_dir/diff_mode"

    # Disable terminal flow control so Ctrl-S can be captured cleanly
    stty -ixon 2>/dev/null || true

    local base_name
    base_name="$(basename "$target_dir")"

    local q_script q_target q_base q_editor
    printf -v q_script '%q' "$SCRIPT_PATH"
    printf -v q_target '%q' "$target_dir"
    printf -v q_base '%q' "$base_name"
    printf -v q_editor '%q' "$editor_cmd"

    local header_mode="full"
    local header_lines=3
    if fzf_at_least 0.63.0; then
        header_mode="inline"
        header_lines=1
    elif fzf_at_least 0.59.0; then
        header_mode="compact"
        header_lines=2
    fi

    local path_field=2
    local delim=$'\t'
    local with_nth="1"
    if fzf_at_least 0.52.0; then
        path_field=6
        delim=$'│|\t'
        with_nth="1..5"
    fi

    local reload_cmd="reload"
    fzf_at_least 0.36.0 && reload_cmd="reload-sync"

    local reload_scan="$q_script --scan-state $q_target $recursive $q_state $max_depth $header_mode"
    local reload_sync="$q_script --sync-state $q_target $recursive $q_state $max_depth $header_mode"
    local reload_fetch="$q_script --fetch-state $q_target $recursive $q_state $max_depth $header_mode"

    local preview_pct="${CONFIG_PREVIEW_PERCENT:-50}"
    [[ "$preview_pct" =~ ^[0-9]+$ ]] || preview_pct=50
    local preview2_pct="${CONFIG_PREVIEW2_PERCENT:-45}"
    [[ "$preview2_pct" =~ ^[0-9]+$ ]] || preview2_pct=45
    local refresh_interval="${CONFIG_REFRESH_INTERVAL:-30}"
    [[ "$refresh_interval" =~ ^[0-9]+$ ]] || refresh_interval=30

    # fzf's <N(...) threshold is evaluated against preview pane width; flip at ~90 terminal cols
    local flip_threshold=$((preview_pct * 90 / 100))
    ((flip_threshold < 30)) && flip_threshold=30

    local -a fzf_args=(
        --ansi
        --no-multi
        --no-hscroll
        --pointer=" "
        "--delimiter=${delim}"
        "--with-nth=${with_nth}"
        "--header-lines=${header_lines}"
        "--prompt=󰊢 repowatch [${base_name}] ❯ "
    )

    if ! fzf_has_custom_colors; then
        if fzf_at_least 0.52.0; then
            fzf_args+=("--color=hl:reverse,hl+:bold:reverse,selected-hl:reverse")
        else
            fzf_args+=("--color=hl:reverse,hl+:bold:reverse")
        fi
    fi

    if fzf_at_least 0.51.0; then
        fzf_args+=(--highlight-line)
    fi

    if fzf_at_least 0.54.0; then
        local info_refresh=0
        fzf_at_least 0.73.0 && info_refresh="$refresh_interval"
        fzf_args+=("--info-command=$q_script --info-helper $q_state $info_refresh")
    fi

    if fzf_at_least 0.59.0; then
        local header_border_style="line"
        fzf_at_least 0.72.0 && header_border_style="inline"
        fzf_args+=(
            "--header-lines-border=${header_border_style}"
            --list-border=rounded
        )
    fi

    if fzf_at_least 0.60.0; then
        fzf_args+=("--accept-nth=${path_field}")
    fi

    if fzf_at_least 0.61.0; then
        fzf_args+=(--ghost="Filter repo, branch, status...")
    fi

    if fzf_at_least 0.63.0; then
        local footer_border_style="line"
        fzf_at_least 0.72.0 && footer_border_style="inline"
        local footer_text="󰌑 ${CONFIG_ICON_VIEW} · ^t ${CONFIG_ICON_SESSION} · ^d ${CONFIG_ICON_DIRTY} · ^e ${CONFIG_ICON_EDIT} · ^g ${CONFIG_ICON_WEB} · ^o ${CONFIG_ICON_SHELL} · ^r ${CONFIG_ICON_REFRESH} · ^s ${CONFIG_ICON_SYNC} · ^u ${CONFIG_ICON_UPSTREAM}"
        if fzf_at_least 0.77.0; then
            footer_text="󰌑 view · ^t sess · ^d dirty · ^e edit · ^g web · ^o sh"$'\n'"^r scan · ^s sync · ^u fetch · ^v pane · ^f diff · ^x/^z hide"
        fi
        fzf_args+=(
            --layout=reverse
            "--footer=${footer_text}"
            "--footer-border=${footer_border_style}"
            "--list-label=$(format_list_label "$base_name" "$state_dir")"
        )
    fi

    if fzf_at_least 0.71.0; then
        fzf_args+=(
            --track
            "--id-nth=${path_field}"
        )
    fi

    if fzf_at_least 0.77.0; then
        fzf_args+=(
            "--preview=$q_script --preview-status {${path_field}}"
            "--preview-window=right:${preview_pct}%:wrap:border-rounded,~3,<${flip_threshold}(down,45%,border-rounded)"
            "--preview-label= 󰊢 Status "
            "--preview2=$q_script --preview-diff {${path_field}}"
            "--preview2-window=${preview2_pct}%:wrap:border-rounded"
            "--preview2-label= ${CONFIG_ICON_DIRTY} Changes "
        )
    else
        fzf_args+=(
            "--preview=$q_script --preview-helper {${path_field}}"
            "--preview-window=right:${preview_pct}%:wrap:border-left"
        )
    fi

    # Keybindings (never touch ctrl-h/j/k/l/\ — reserved for tmux-tilit)
    local bind_dirty="ctrl-d:execute-silent($q_script --toggle-dirty-helper $q_state)+${reload_cmd}($reload_scan)"
    local bind_refresh="ctrl-r:${reload_cmd}($reload_scan)"
    local bind_sync="ctrl-s:${reload_cmd}($reload_sync)"
    local bind_fetch="ctrl-u:${reload_cmd}($reload_fetch)"

    if fzf_at_least 0.63.0; then
        local restore_list_label="bg-transform-list-label($q_script --list-label-helper $q_base $q_state)"
        bind_dirty="${bind_dirty}+${restore_list_label}"
        bind_refresh="ctrl-r:change-list-label( ${CONFIG_ICON_REFRESH} Refreshing... )+${reload_cmd}($reload_scan)+${restore_list_label}"
        bind_sync="ctrl-s:change-list-label( ${CONFIG_ICON_SYNC} Syncing... )+${reload_cmd}($reload_sync)+${restore_list_label}"
        bind_fetch="ctrl-u:change-list-label( ${CONFIG_ICON_UPSTREAM} Fetching... )+${reload_cmd}($reload_fetch)+${restore_list_label}"
        fzf_args+=("--bind=focus:bg-transform-preview-label($q_script --preview-label-helper status {${path_field}})")
    fi

    fzf_args+=(
        "--bind=${bind_dirty}"
        "--bind=ctrl-e:execute($q_editor {${path_field}} < /dev/tty > /dev/tty 2>&1)+${reload_cmd}($reload_scan)"
        "--bind=ctrl-g:execute-silent($q_script --browser-helper {${path_field}})"
        "--bind=ctrl-o:execute(cd {${path_field}} && \${SHELL:-bash} < /dev/tty > /dev/tty 2>&1)+${reload_cmd}($reload_scan)"
        "--bind=${bind_refresh}"
        "--bind=${bind_sync}"
        "--bind=${bind_fetch}"
    )

    if fzf_at_least 0.52.0 && fzf_at_least 0.45.0; then
        local bind_click="click-header:transform-nth($q_script --header-nth-helper)"
        if fzf_at_least 0.63.0; then
            bind_click="${bind_click}+bg-transform-list-label($q_script --list-label-helper $q_base $q_state)"
        fi
        fzf_args+=("--bind=${bind_click}")
    fi

    if fzf_at_least 0.73.0 && ((refresh_interval > 0)); then
        # Non-blocking reload only: reload-sync inside every() with --track --id-nth freezes input
        fzf_args+=("--bind=every(${refresh_interval}):bg-transform($q_script --auto-refresh-helper $q_target $recursive $q_state $max_depth $header_mode)")
    fi

    if fzf_at_least 0.77.0; then
        fzf_args+=(
            "--bind=ctrl-v:toggle-preview2"
            "--bind=ctrl-f:transform($q_script --toggle-diff-helper $q_state $path_field)"
            "--bind=ctrl-x:exclude"
            "--bind=ctrl-z:restore-excluded"
        )
    fi

    fzf_args+=("--expect=enter,ctrl-t,ctrl-c,esc")

    while true; do
        local selected
        selected="$("$SCRIPT_PATH" --scan-state "$target_dir" "$recursive" "$state_dir" "$max_depth" "$header_mode" | fzf "${fzf_args[@]}" || true)"

        local key
        key="$(echo "$selected" | head -n1)"
        local selection
        selection="$(echo "$selected" | sed 1d)"

        if [ -z "$selection" ] || [[ "$key" == "esc" || "$key" == "ctrl-c" ]]; then
            break
        fi

        local repo_path="${selection##*$'\t'}"

        if [ -n "$repo_path" ] && [ -d "$repo_path" ]; then
            if [[ "$key" == "ctrl-t" ]] || [ "$session_mode" = "true" ]; then
                open_session_tool "$repo_path"
                break
            fi
            open_view_tool "$repo_path"
        else
            break
        fi
    done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
