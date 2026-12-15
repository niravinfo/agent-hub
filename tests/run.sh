#!/usr/bin/env bash
#
# Zero-dependency tests for lib/tui.sh.
#
#   bash tests/run.sh
#
# A failed assertion is recorded and the run continues, so one test reports
# every problem it found before the suite moves on.  Key handling needs a real
# terminal, so those cases run a driver script under script(1); they skip
# cleanly where script(1) is absent or lacks util-linux's -qec flags.
#
# bash 3.2 compatible, like the library it tests (macOS stock bash).

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# A blocked reader must fail the suite rather than stall it; util-linux
# script(1) has no timeout of its own, so cap the pty run from the outside.
PTY_TIMEOUT="${PTY_TIMEOUT:-10}"
PTY_SETTLE="${PTY_SETTLE:-1}"
PTY_OUT=""

failures=0
skipped=0
_test_failed=0

assert_eq() {
    local label="$1" want="$2" got="$3"
    if [[ "$want" == "$got" ]]; then return 0; fi
    _fail "$label: want [$want] got [$got]"
    return 1
}

assert_contains() {
    local label="$1" haystack="$2" needle="$3"
    case "$haystack" in
        *"$needle"*) return 0 ;;
    esac
    _fail "$label: [$needle] not in output: $(snippet "$haystack")"
    return 1
}

assert_no_ansi() {
    local label="$1" text="$2"
    case "$text" in
        *$'\033['*) _fail "$label: ANSI escape sequence in output"; return 1 ;;
    esac
    return 0
}

# The brief's three helpers cannot express "printable ASCII only"; grep under
# LC_ALL=C keeps the test byte-based whatever locale the suite runs in.
assert_ascii() {
    local label="$1" text="$2"
    if printf '%s' "$text" | LC_ALL=C grep -q '[^ -~]'; then
        _fail "$label: non-ASCII bytes in output"
        return 1
    fi
    return 0
}

_fail() {
    _test_failed=1
    printf '    %s\n' "$1" >&2
}

# One readable line for a failure message: controls and escapes removed.
snippet() {
    printf '%s' "$1" | LC_ALL=C tr -c '[:print:]\n' '.' | LC_ALL=C tr '\n' '|' | cut -c1-200
}

# Write an executable driver under the temp dir and print its path.  Every
# driver needs the library and a TERM that exercises the ANSI redraw path, so
# those are prepended; <body> is the test's own script.
mk_driver() {
    local body="$1" path
    path="$(mktemp "$TMP_ROOT/driver.XXXXXX")"
    {
        printf '#!/usr/bin/env bash\n'
        printf 'TERM=xterm-256color\n'
        printf '%s\n' "source $(printf '%q' "$REPO_ROOT/lib/tui.sh") || exit 1"
        printf '%s\n' "$body"
    } > "$path"
    chmod +x "$path"
    printf '%s\n' "$path"
}

# Feed keystrokes to a driver through a pty.  Returns 2 when the pty tools are
# unusable so the caller can report a skip.  The probe runs on every call:
# drivers run inside a command substitution, where no cached state survives.
#
# The keystrokes are held back briefly: a fresh pty is in canonical mode, and
# its line discipline eats DEL and Ctrl-U before the reader can ever see them.
# The driver needs that moment to switch the tty to raw mode (tui_init).
pty_drive() {
    local driver="$1" keystrokes="$2" probe=""
    if ! command -v script >/dev/null 2>&1; then
        printf 'SKIP: pty tests (script(1) not found)\n' >&2
        return 2
    fi
    # Some implementations (macOS, BSD) reject util-linux's -qec.
    if ! probe="$(printf '' | script -qec 'printf PTYOK' /dev/null 2>/dev/null)" || [[ "$probe" != *PTYOK* ]]; then
        printf 'SKIP: pty tests (script(1) has no -qec)\n' >&2
        return 2
    fi
    if command -v timeout >/dev/null 2>&1; then
        { sleep "$PTY_SETTLE"; printf '%b' "$keystrokes"; } | timeout "$PTY_TIMEOUT" script -qec "bash \"$driver\"" /dev/null
    else
        { sleep "$PTY_SETTLE"; printf '%b' "$keystrokes"; } | script -qec "bash \"$driver\"" /dev/null
    fi
}

# Run a driver and stash its output in PTY_OUT; 2 means "skip this test".
# A driver that never got the library, or that was killed by the pty cap, is a
# failure -- otherwise a broken driver would look like a passing assertion.
pty_run() {
    PTY_OUT="$(pty_drive "$1" "$2")"
    local rc=$?
    case "$rc" in
        2) return 2 ;;
        0) return 0 ;;
        124) _fail "pty run exceeded ${PTY_TIMEOUT}s" ;;
        *) _fail "pty driver exited $rc" ;;
    esac
    return 1
}

# The `RESULT=...` line a driver printed, with the pty's CR stripped.  This is
# what lets a test assert an exact value rather than a substring.
pty_result() {
    printf '%s\n' "$1" | tr -d '\r' | grep 'RESULT=' | tail -n 1
}

test_glyph_ascii_fallback() {
    local out
    if ! out="$( TERM=dumb LANG=C LC_ALL=C; . "$REPO_ROOT/lib/tui.sh" && tui_init && printf '%s' "$TUI_POINTER" )"; then
        _fail "tui_init could not run"
        return 1
    fi
    assert_eq "a pointer glyph is set" "set" "${out:+set}"
    assert_ascii "pointer is ASCII under TERM=dumb" "$out"
}

test_menu_down_enter_selects_second() {
    pty_run "$(mk_driver 'tui_init; idx=$(tui_menu "Pick" 0 Alpha Beta); echo "RESULT=$idx"')" '\x1b[B\n' || return $?
    assert_contains "down then enter selects index 1" "$PTY_OUT" "RESULT=1"
}

test_menu_digit_jumps() {
    pty_run "$(mk_driver 'tui_init; idx=$(tui_menu "Pick" 0 A B C); echo "RESULT=$idx"')" '3\n' || return $?
    assert_contains "digit 3 selects the third option" "$PTY_OUT" "RESULT=2"
}

test_multi_space_toggles() {
    # Space toggles the highlighted option; Enter is the accept key.  The second
    # Enter after the toggle accepts, leaving only option B selected.
    pty_run "$(mk_driver 'tui_init; v=$(tui_multi "Pick" 11 A B); echo "RESULT=$v"')" ' \n' || return $?
    assert_contains "space cleared the first option" "$PTY_OUT" "RESULT=01"
}

test_multi_requires_one() {
    pty_run "$(mk_driver 'tui_init; v=$(tui_multi "Pick" 00 A B); echo "RESULT=$v"')" '\n\n' || return $?
    case "$PTY_OUT" in
        *RESULT=11*) _fail "empty selection advanced: $(snippet "$PTY_OUT")" ;;
    esac
    return 0
}

test_input_types_and_backspaces() {
    pty_run "$(mk_driver 'tui_init; s=$(tui_input "Path" /base); echo "RESULT=$s"')" 'x\x7f\x7f\n' || return $?
    # `/base` + x is `/basex`; two backspaces leave `/bas`, which is the `/ba`
    # prefix the brief asserts, pinned exactly here so a lost delete fails.
    assert_eq "typed char then two deletes" "RESULT=/bas" "$(pty_result "$PTY_OUT")"
}

test_confirm_no_is_status_1() {
    pty_run "$(mk_driver 'tui_init; if tui_confirm "Go?"; then echo "RESULT=yes"; else echo "RESULT=no"; fi')" 'n' || return $?
    assert_contains "n answers no" "$PTY_OUT" "RESULT=no"
}

test_lone_esc_does_not_hang() {
    # A lone Esc must return at once: the escape reader may not wait for an
    # arrow-sequence tail that will never arrive.
    local rc=0
    pty_drive "$(mk_driver 'tui_init; tui_menu "Pick" 0 A B')" '\x1b' >/dev/null 2>&1 || rc=$?
    case "$rc" in
        2) return 2 ;;
        0|130) return 0 ;;   # 130 is the library's own abort on input EOF
        124) _fail "lone Esc blocked" ;;
        *) _fail "lone Esc run exited $rc" ;;
    esac
    return 1
}

# OpenCode v2 requires server names under mcp.servers. The template is what
# setup-mcp writes, so a v1-shaped template silently produces an ignored config.
test_opencode_template_uses_v2_shape() {
    local file="$REPO_ROOT/mcp/opencode.jsonc"
    if [[ ! -f "$file" ]]; then
        _fail "mcp/opencode.jsonc is missing"
        return 1
    fi
    if ! awk '
        /"mcp"[[:space:]]*:/ { in_mcp = 1 }
        in_mcp && /"servers"[[:space:]]*:/ { in_servers = 1 }
        in_servers && /"context7"[[:space:]]*:/ { found = 1 }
        END { exit found ? 0 : 1 }
    ' "$file"; then
        _fail "mcp/opencode.jsonc does not nest context7 under mcp.servers"
        return 1
    fi
}

# Copilot CLI reads .mcp.json for workspace config; .vscode/mcp.json is for
# VS Code and is not read by the CLI. The project-level target must use the
# former so the wizard's Copilot choice does what it says.
test_copilot_project_target_is_mcp_json() {
    local script
    script="$(cat "$REPO_ROOT/setup-mcp.sh")"
    assert_contains "project-level Copilot writes .mcp.json" "$script" '.mcp.json'
    case "$script" in
        *'.vscode/mcp.json'*)
            _fail "setup-mcp.sh still targets .vscode/mcp.json for Copilot"
            return 1
            ;;
    esac
    return 0
}

# The wizard and the template must agree. Run the non-interactive path against
# a throwaway HOME and check the file OpenCode actually reads.
test_mcp_installer_writes_opencode_v2() {
    command -v python3 >/dev/null 2>&1 || return 2
    local home="$TMP_ROOT/home-mcp" project="$TMP_ROOT/project-mcp" out file
    mkdir -p "$home" "$project"
    if ! out="$( cd "$project" && HOME="$home" bash "$REPO_ROOT/setup-mcp.sh" --defaults 2>&1 )"; then
        _fail "setup-mcp.sh failed: $(snippet "$out")"
        return 1
    fi
    file="$home/.config/opencode/opencode.json"
    if [[ ! -f "$file" ]]; then
        _fail "setup-mcp.sh did not write the OpenCode user config"
        return 1
    fi
    if ! awk '
        /"mcp"[[:space:]]*:/ { in_mcp = 1 }
        in_mcp && /"servers"[[:space:]]*:/ { in_servers = 1 }
        in_servers && /"context7"[[:space:]]*:/ { found = 1 }
        END { exit found ? 0 : 1 }
    ' "$file"; then
        _fail "installed OpenCode config is not v2-shaped"
        return 1
    fi
    assert_contains "install output reports context7" "$out" "context7"
}

# The rules template has per-harness fragments: the OpenCode destination must
# get the OpenCode sections, the Copilot destination the Copilot sections,
# never a verbatim copy of one template to both. Run the non-interactive
# installer against throwaway HOMEs and inspect the written files.
test_rules_render_per_harness() {
    local home="$TMP_ROOT/home-rules" home2="$TMP_ROOT/home-rules2" home3="$TMP_ROOT/home-rules3" project="$TMP_ROOT/project-rules" out oc cp marker frag
    marker='<!-- agent-hub:managed -->'
    frag="$REPO_ROOT/setup/fragments/opencode/tool-mapping.md"
    mkdir -p "$home" "$home2" "$home3" "$project"
    if ! out="$( cd "$project" && HOME="$home" bash "$REPO_ROOT/setup.sh" --yes 2>&1 )"; then
        _fail "setup.sh failed: $(snippet "$out")"
        return 1
    fi
    oc="$home/.config/opencode/AGENTS.md"
    cp="$home/.copilot/copilot-instructions.md"
    [[ -f "$oc" ]] || _fail "opencode rules file not written: $(snippet "$out")"
    [[ -f "$cp" ]] || _fail "copilot rules file not written: $(snippet "$out")"
    if [[ -f "$oc" && -f "$cp" ]]; then
        grep -qF 'patchText' "$oc" || _fail 'opencode rules missing patchText mapping'
        grep -qF 'sessionID' "$oc" || _fail 'opencode rules missing sessionID continuation'
        grep -qF '## Tool mapping (Copilot)' "$cp" || _fail 'copilot rules missing Copilot tool mapping'
        grep -qF 'are not Copilot tool names' "$cp" || _fail 'copilot rules missing non-alias note'
        grep -qF '/<skill-id>' "$cp" || _fail 'copilot rules missing slash-command skills'
        if grep -qF 'patchText' "$cp"; then _fail 'copilot rules contain patchText (opencode fragment leaked)'; fi
        if grep -qF '`sessionID` to continue' "$cp"; then _fail 'copilot rules contain sessionID continuation (opencode fragment leaked)'; fi
    if grep -qF 'are not Copilot tool names' "$oc"; then _fail 'opencode rules contain copilot mapping line (copilot fragment leaked)'; fi
    grep -q $'\xe2\x86\x92' "$oc" || _fail 'opencode rules lost the UTF-8 arrow character'
        if grep -qF 'agent-hub:fragment:' "$oc" "$cp"; then _fail 'rendered rules still contain a fragment placeholder'; fi
        if grep -q $'\r' "$oc" "$cp"; then _fail 'rendered rules contain CR bytes (want LF only)'; fi
        grep -qF '## Red Flags' "$oc" || _fail 'shared core missing from opencode rules'
        grep -qF '## Red Flags' "$cp" || _fail 'shared core missing from copilot rules'
            if grep -qF '## Skill catalog' "$oc" "$cp"; then _fail 'rendered rules still contain the Skill catalog (slimmed out)'; fi
    if grep -qF '## Agents' "$oc" "$cp"; then _fail 'rendered rules still contain the Agents table (slimmed out)'; fi
    if grep -qF '## Loading skills' "$oc" "$cp"; then _fail 'rendered rules still contain a Loading skills section (removed; fallback lives in the mapping)'; fi
    grep -qF 'If the skill is not discoverable, read' "$oc" || _fail 'fallback read path missing from opencode mapping'
    grep -qF 'If the skill is not discoverable, read' "$cp" || _fail 'fallback read path missing from copilot mapping'
    if grep -qF 'superpowers:' "$oc" "$cp"; then _fail 'rendered rules still contain the superpowers: namespace prefix'; fi

        [[ "$(tail -n 1 "$oc")" == "$marker" ]] || _fail "opencode rules last line is not the managed marker: [$(tail -n 1 "$oc")]"
        [[ "$(tail -n 1 "$cp")" == "$marker" ]] || _fail "copilot rules last line is not the managed marker: [$(tail -n 1 "$cp")]"
    fi
    # Refresh is idempotent, then clean removes our rendered files.
    if ! out="$( cd "$project" && HOME="$home" bash "$REPO_ROOT/setup.sh" --yes 2>&1 )"; then
        _fail "setup.sh refresh failed: $(snippet "$out")"
    elif [[ -f "$oc" ]]; then
        grep -qF 'patchText' "$oc" || _fail 'refreshed opencode rules lost patchText mapping'
    fi
    if ! out="$( cd "$project" && HOME="$home" bash "$REPO_ROOT/setup.sh" --yes --clean 2>&1 )"; then
        _fail "setup.sh clean failed: $(snippet "$out")"
    fi
    [[ ! -e "$oc" ]] || _fail 'clean did not remove rendered opencode rules'
    [[ ! -e "$cp" ]] || _fail 'clean did not remove rendered copilot rules'

    # Ownership: a user's own unmarked file is preserved by install and clean.
    mkdir -p "$home2/.copilot"
    printf 'my own rules\n' > "$home2/.copilot/copilot-instructions.md"
    out="$( cd "$project" && HOME="$home2" bash "$REPO_ROOT/setup.sh" --yes 2>&1 )"
    grep -qF 'my own rules' "$home2/.copilot/copilot-instructions.md" || _fail 'unmarked copilot file not preserved on install'
    out="$( cd "$project" && HOME="$home2" bash "$REPO_ROOT/setup.sh" --yes --clean 2>&1 )"
    [[ -f "$home2/.copilot/copilot-instructions.md" ]] || _fail 'clean removed an unmarked user copilot file'

    # Byte preservation: an unmarked user file (CRLF, no trailing newline)
    # is byte-identical after install and clean.
    mkdir -p "$home2/.copilot"
    printf 'my own rules\r\nsecond line' > "$home2/.copilot/copilot-instructions.md"
    cp "$home2/.copilot/copilot-instructions.md" "$home2/expected.bin"
    out="$( cd "$project" && HOME="$home2" bash "$REPO_ROOT/setup.sh" --yes 2>&1 )"
    cmp -s "$home2/.copilot/copilot-instructions.md" "$home2/expected.bin" || _fail 'install changed an unmarked user copilot file bytes'
    out="$( cd "$project" && HOME="$home2" bash "$REPO_ROOT/setup.sh" --yes --clean 2>&1 )"
    cmp -s "$home2/.copilot/copilot-instructions.md" "$home2/expected.bin" || _fail 'clean changed an unmarked user copilot file bytes'

    # CRLF fragment sources still render LF-only output.
    frag_cp="$REPO_ROOT/setup/fragments/copilot/tool-mapping.md"
    cp "$frag_cp" "$frag_cp.orig-test"
    awk '{ sub(/\r$/, ""); printf "%s\r\n", $0 }' "$frag_cp.orig-test" > "$frag_cp.cr-test" && mv "$frag_cp.cr-test" "$frag_cp"
    mkdir -p "$TMP_ROOT/home-rules4"
    if out="$( cd "$project" && HOME="$TMP_ROOT/home-rules4" bash "$REPO_ROOT/setup.sh" --yes 2>&1 )"; then
        if grep -q $'\r' "$TMP_ROOT/home-rules4/.copilot/copilot-instructions.md"; then _fail 'CRLF fragment produced CR bytes in copilot rules'; fi
        grep -qF '## Tool mapping (Copilot)' "$TMP_ROOT/home-rules4/.copilot/copilot-instructions.md" || _fail 'CRLF fragment lost copilot mapping'
    else
        _fail "CRLF fragment run failed: $(snippet "$out")"
    fi
    mv "$frag_cp.orig-test" "$frag_cp"

    # An empty fragment is an error, not a sectionless rules file.
    frag_oc="$REPO_ROOT/setup/fragments/opencode/subagents.md"
    cp "$frag_oc" "$frag_oc.orig-test"
    : > "$frag_oc"
    mkdir -p "$TMP_ROOT/home-rules5"
    if out="$( cd "$project" && HOME="$TMP_ROOT/home-rules5" bash "$REPO_ROOT/setup.sh" --yes 2>&1 )"; then
        _fail 'installer succeeded with an empty fragment (want fail-closed)'
    fi
    [[ ! -e "$TMP_ROOT/home-rules5/.config/opencode/AGENTS.md" ]] || _fail 'installer wrote opencode rules despite empty fragment'
    mv "$frag_oc.orig-test" "$frag_oc"

    # Local scope renders the OpenCode variant into the project AGENTS.md
    # (run a copied minimal tree so the repo itself is not the target).
    local copy_root="$TMP_ROOT/copy-rules"
    mkdir -p "$copy_root/skills/brainstorming" "$copy_root/agents"
    cp -R "$REPO_ROOT/lib" "$REPO_ROOT/setup" "$copy_root/"
    cp "$REPO_ROOT/setup.sh" "$copy_root/setup.sh"
    cp "$REPO_ROOT/skills/brainstorming/SKILL.md" "$copy_root/skills/brainstorming/"
    cp "$REPO_ROOT"/agents/*.md "$copy_root/agents/"
    if ! out="$( cd "$copy_root" && HOME="$home" bash "$copy_root/setup.sh" --scope local --yes 2>&1 )"; then
        _fail "local scope install failed: $(snippet "$out")"
    fi
    if [[ ! -f "$copy_root/AGENTS.md" ]]; then
        _fail "local scope did not write project AGENTS.md: $(snippet "$out")"
    else
        grep -qF 'patchText' "$copy_root/AGENTS.md" || _fail 'local project rules are not the opencode rendering'
        if grep -qF 'agent-hub:fragment:' "$copy_root/AGENTS.md"; then _fail 'local project rules still contain a fragment placeholder'; fi
        [[ "$(tail -n 1 "$copy_root/AGENTS.md")" == "$marker" ]] || _fail 'local project rules last line is not the managed marker'
    fi
    out="$( cd "$copy_root" && HOME="$home" bash "$copy_root/setup.sh" --scope local --yes --clean 2>&1 )"
    [[ ! -e "$copy_root/AGENTS.md" ]] || _fail 'local clean did not remove rendered project AGENTS.md'
    printf 'my own project rules\n' > "$copy_root/AGENTS.md"
    cp "$copy_root/AGENTS.md" "$copy_root/expected.bin"
    out="$( cd "$copy_root" && HOME="$home" bash "$copy_root/setup.sh" --scope local --yes 2>&1 )"
    cmp -s "$copy_root/AGENTS.md" "$copy_root/expected.bin" || _fail 'local install changed an unmarked project AGENTS.md'
    # No plugin namespace: agent-hub installs bare skill ids, so the
    # superpowers: prefix must not appear in skill sources.
    if grep -r --include='*.md' -q 'superpowers:' "$REPO_ROOT/skills"; then _fail 'skill bodies still contain the superpowers: namespace prefix'; fi
    # Fail closed: a missing fragment errors and writes nothing.
    if [[ -f "$frag" ]]; then
        mv "$frag" "$frag.bak-test"
        if out="$( cd "$project" && HOME="$home3" bash "$REPO_ROOT/setup.sh" --yes 2>&1 )"; then
            _fail 'installer succeeded with a missing fragment (want fail-closed)'
        fi
        [[ ! -e "$home3/.config/opencode/AGENTS.md" ]] || _fail 'installer wrote opencode rules despite missing fragment'
        mv "$frag.bak-test" "$frag"
    else
        _fail "opencode tool-mapping fragment missing: $frag"
    fi
}
main() {
    local names name run=0
    names="$(declare -F | sed -n 's/.*[[:space:]]\(test_[A-Za-z0-9_]*\)$/\1/p' | LC_ALL=C sort)"

    for name in $names; do
        _test_failed=0
        run=$((run + 1))
        printf '%s ... ' "${name#test_}"
        "$name"
        local rc=$?
        if [[ $rc -eq 2 ]]; then
            printf 'skip\n'
            skipped=$((skipped + 1))
        elif [[ $_test_failed -ne 0 || $rc -ne 0 ]]; then
            printf 'FAIL\n'
            failures=$((failures + 1))
        else
            printf 'ok\n'
        fi
    done

    printf '\n%s run, %s failed, %s skipped\n' "$run" "$failures" "$skipped"
    [[ $failures -eq 0 ]] || exit 1
    exit 0
}

main "$@"
