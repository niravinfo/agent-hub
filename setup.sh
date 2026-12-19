#!/usr/bin/env bash
#
# Installs this repo's skills and agents into agent discovery locations.
#
# OpenCode and VS Code Copilot both auto-discover ~/.agents/skills and
# .agents/skills, so either scope works with zero configuration. Claude Code
# does not discover that shared directory, so Claude-selected runs also
# install skills into ~/.claude/skills (global) or <project>/.claude/skills (local).
#
#   Default scope: global (~/.agents/skills) - available in every project.
#   --scope local: .agents/skills plus a rendered AGENTS.md copy inside one project
#   folder (you are asked for the path; this repo is the default), plus a rendered
#   CLAUDE.md when Claude is selected. Local
#   scope never touches user-level files; an existing AGENTS.md that differs
#   from the setup/AGENTS.md template is left alone.
#
#   Default mode: copy. Re-run to refresh after editing ./skills.
#   --mode link:  symlink per skill so edits apply immediately.
#
#   --clean removes only entries it can prove are its own (symlinks, or
#   directories containing a matching SKILL.md). It never follows links.
#   For the Claude skills directory the proof is stricter: a link to our
#   source, or a directory whose SKILL.md is byte-identical to the source.
#
#   Interactive by default: on a real terminal a bare ./setup.sh drives an
#   arrow-key wizard - what to do (install or clean), which harnesses to
#   configure (OpenCode, Copilot and/or Claude checkboxes; at least one), how to
#   install skills (copy or link shortcut), and where (global or local
#   scope). It then prints a summary and asks to proceed before changing
#   anything. Pass any flag explicitly to skip its question; --yes answers
#   everything with defaults (automation/CI). Prompts appear only on a real
#   terminal; pipes and CI fall back to defaults silently.
#
#   Skills discovery is not intent mapping: OpenCode, VS Code Copilot and
#   Claude Code find their own skills on their own, but none forces the discipline of
#   loading a matching skill before work starts. All three always-on files below
#   are always installed (they are required for skills to load properly):
#       OpenCode  ~/.config/opencode/AGENTS.md          every session
#       Copilot   ~/.copilot/copilot-instructions.md    every repository (Agent Host;
#                                                       Local agent uses profile storage)
#       Claude    ~/.claude/CLAUDE.md                   every project (user instructions)
#   All three are rendered per harness from setup/AGENTS.md plus
#   setup/fragments/<harness>/ (the same rendering local scope installs
#   at a project root). A file that differs from the rendered rules is
#   left alone unless it carries the managed marker; --clean removes
#   only copies that still match.
#
# Idempotent. No dependencies beyond bash/coreutils. No sudo required.
#
# Usage:
#   ./setup.sh
#   ./setup.sh --mode link
#   ./setup.sh --scope local --mode link
#   ./setup.sh --clean
#   ./setup.sh --yes            # answer everything with defaults (CI-safe)
#   ./setup.sh --skip-claude    # exclude Claude Code (defaults include it)

set -euo pipefail

scope="global"
mode="copy"
clean=0
yes_all=0
interactive=0
scope_explicit=0
mode_explicit=0
skip_opencode_rules=0
skip_copilot_rules=0
skip_claude_rules=0
skip_claude_explicit=0

usage() {
    sed -n '2,56p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --scope)
            [[ $# -ge 2 ]] || { echo "error: --scope needs a value" >&2; exit 2; }
            scope="$2"; scope_explicit=1; shift 2 ;;
        --mode)
            [[ $# -ge 2 ]] || { echo "error: --mode needs a value" >&2; exit 2; }
            mode="$2"; mode_explicit=1; shift 2 ;;
        --clean) clean=1; shift ;;
        --yes|--no-prompt|--non-interactive) yes_all=1; shift ;;
        --skip-claude) skip_claude_rules=1; skip_claude_explicit=1; shift ;;
        --interactive) interactive=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "error: unknown argument: $1" >&2; usage; exit 2 ;;
    esac
done

case "$scope" in global|local) ;; *) echo "error: --scope must be global or local" >&2; exit 2 ;; esac
case "$mode" in copy|link) ;; *) echo "error: --mode must be copy or link" >&2; exit 2 ;; esac

can_prompt() { [[ -t 0 && -t 1 ]]; }

if [[ $interactive == "1" && $yes_all == "1" ]]; then
    echo "error: cannot combine --interactive with --yes/--no-prompt" >&2; exit 2
fi
if [[ $interactive == "1" ]] && ! can_prompt; then
    echo "error: --interactive requested but no terminal is attached. Run in a terminal or pass flags explicitly." >&2; exit 2
fi

quiet=0
if [[ $yes_all == "1" ]]; then quiet=1; fi
if [[ $interactive == "0" ]] && ! can_prompt; then quiet=1; fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
skills_dir="$repo_root/skills"
template_agents="$repo_root/setup/AGENTS.md"
fragments_dir="$repo_root/setup/fragments"
local_target="$repo_root"

# The interactive wizard is the shared, dependency-free arrow-key layer; it
# draws to stderr and hands values back on stdout.
# shellcheck source=lib/tui.sh
source "$repo_root/lib/tui.sh"

# Where skills land for the current scope. The wizard's summary and the
# install/clean block below must agree, so both read the target from here.
skills_target_dir() {
    if [[ "$scope" == "global" ]]; then
        printf '%s' "$HOME/.agents/skills"
    else
        printf '%s' "$local_target/.agents/skills"
    fi
}

claude_skills_target_dir() {
    if [[ "$scope" == "global" ]]; then
        printf '%s' "$HOME/.claude/skills"
    else
        printf '%s' "$local_target/.claude/skills"
    fi
}

if [[ $quiet == "0" ]]; then
    tui_init
    if [[ $clean == "0" ]]; then
        # No --clean flag: ask install vs clean. (A passed --clean skips this.)
        choice="$(tui_menu "What do you want to do?" 0 "Install skills" "Clean up installed files")"
        if [[ "$choice" == "1" ]]; then clean=1; fi
    fi
    harness_title="Which harness do you want to configure?"
    if [[ $clean == "1" ]]; then harness_title="Which rules files apply?"; fi
    # Checkboxes, not a "Both" entry: neither on is refused by the widget, so
    # the old one-of-three menu becomes a bitstring of skips.
    harness_default="111"
    [[ $skip_claude_explicit == "1" ]] && harness_default="110"
    chosen="$(tui_multi "$harness_title" "$harness_default" "OpenCode" "Copilot" "Claude")"
    [[ "${chosen:0:1}" == "1" ]] || skip_opencode_rules=1
    [[ "${chosen:1:1}" == "1" ]] || skip_copilot_rules=1
    if [[ $skip_claude_explicit == "0" ]]; then
        [[ "${chosen:2:1}" == "1" ]] || skip_claude_rules=1
    fi
    if [[ $clean == "0" && $mode_explicit == "0" ]]; then
        choice="$(tui_menu "How should skill files be installed?" 0 "Copy (safe snapshot; re-run to refresh)" "Link shortcut (symlink; edits apply immediately)")"
        if [[ "$choice" == "1" ]]; then mode="link"; fi
    fi
    if [[ $scope_explicit == "0" ]]; then
        choice="$(tui_menu "Where should skills be installed?" 0 "Global (~/.agents/skills, every project)" "Local (a single project folder)")"
        if [[ "$choice" == "1" ]]; then scope="local"; fi
    fi
    if [[ "$scope" == "local" ]]; then
        while true; do
            answer="$(tui_input "Target project path" "$repo_root")"
            [[ -n "$answer" ]] || answer="$repo_root"
            case "$answer" in ~*) answer="${answer/#\~/$HOME}" ;; esac
            case "$answer" in /*) candidate="$answer" ;; *) candidate="$repo_root/$answer" ;; esac
            if [[ -d "$candidate" ]]; then local_target="$(cd "$candidate" && pwd)"; break; fi
            echo "  Directory not found. Enter an existing folder or empty for default." >&2
        done
    fi

    # Summary + confirm: the wizard is the only place that knows every answer,
    # so it is the last chance to catch a wrong scope before anything is written.
    target_dir="$(skills_target_dir)"
    harness=""
    [[ $skip_opencode_rules == "0" ]] && harness="OpenCode"
    [[ $skip_copilot_rules == "0" ]] && harness="${harness:+$harness + }Copilot"
    [[ $skip_claude_rules == "0" ]] && harness="${harness:+$harness + }Claude"
    action="Install"
    [[ $clean == "1" ]] && action="Clean"
    rules_targets=""; agents_targets=""
    if [[ "$scope" == "global" ]]; then
        if [[ $skip_opencode_rules == "0" ]]; then
            rules_targets="$HOME/.config/opencode/AGENTS.md"
            agents_targets="$HOME/.config/opencode/agents"
        fi
        if [[ $skip_copilot_rules == "0" ]]; then
            rules_targets="${rules_targets:+$rules_targets, }$HOME/.copilot/copilot-instructions.md"
            agents_targets="${agents_targets:+$agents_targets, }$HOME/.copilot/agents"
        fi
        if [[ $skip_claude_rules == "0" ]]; then
            rules_targets="${rules_targets:+$rules_targets, }$HOME/.claude/CLAUDE.md"
            agents_targets="${agents_targets:+$agents_targets, }$HOME/.claude/agents"
        fi
    else
        rules_targets="$local_target/AGENTS.md"
        if [[ $skip_opencode_rules == "0" ]]; then agents_targets="$local_target/.opencode/agents"; fi
        if [[ $skip_copilot_rules == "0" ]]; then
            agents_targets="${agents_targets:+$agents_targets, }$local_target/.github/agents"
        fi
        if [[ $skip_claude_rules == "0" ]]; then
            rules_targets="${rules_targets:+$rules_targets, }$local_target/CLAUDE.md"
            agents_targets="${agents_targets:+$agents_targets, }$local_target/.claude/agents"
        fi
    fi

    skills_display="$target_dir"
    [[ $skip_claude_rules == "0" ]] && skills_display="$target_dir, $(claude_skills_target_dir)"
    tui_banner "Setup summary"
    printf '  action   %s\n' "$action" >&2
    printf '  harness  %s\n' "$harness" >&2
    printf '  mode     %s\n' "$mode" >&2
    printf '  scope    %s\n' "$scope" >&2
    printf '  skills   %s\n' "$skills_display" >&2
    printf '  rules    %s\n' "$rules_targets" >&2
    printf '  agents   %s\n' "$agents_targets" >&2
    if ! tui_confirm "Proceed?"; then
        tui_cleanup
        echo "nothing was changed"
        exit 0
    fi
    tui_cleanup
fi

target_dir="$(skills_target_dir)"

[[ -d "$skills_dir" ]] || { echo "error: skills directory not found: $skills_dir" >&2; exit 1; }

marker='<!-- agent-hub:managed -->'

remove_managed() {
    local path="$1"
    [[ -e "$path" || -L "$path" ]] || return 0
    if [[ -L "$path" ]]; then
        rm "$path"
        echo "  unlinked $path"
    elif [[ -f "$path" ]]; then
        if grep -qF "$marker" "$path" 2>/dev/null; then
            rm "$path"
            echo "  removed  $path"
        else
            echo "  skipped  $path - not created by this script" >&2
        fi
    elif [[ -d "$path" ]]; then
        if [[ -f "$path/SKILL.md" ]]; then
            rm -rf "$path"
            echo "  removed  $path"
        else
            echo "  skipped  $path - exists but is not a managed skill directory" >&2
        fi
    fi
}

# Claude skills ownership: ~/.claude/skills is pre-existing user territory, so a
# destination counts as ours only as a link to our source or a directory whose
# SKILL.md is byte-identical to the source. Anything else is left untouched.
claude_skill_ours() { # $1 = dst, $2 = src (skill dir without trailing slash)
    local dst="$1" src="$2" src_abs target
    [[ -e "$dst" || -L "$dst" ]] || return 0
    if [[ -L "$dst" ]]; then
        src_abs="$(cd "$src" && pwd)"
        target="$(readlink "$dst")"
        [[ "$target" == "$src_abs" ]]
        return
    fi
    [[ -d "$dst" && -f "$dst/SKILL.md" && -f "$src/SKILL.md" ]] || return 1
    cmp -s "$src/SKILL.md" "$dst/SKILL.md"
}

remove_managed_claude_skill() { # $1 = dst, $2 = src
    local path="$1" src="$2"
    [[ -e "$path" || -L "$path" ]] || return 0
    if ! claude_skill_ours "$path" "$src"; then
        echo "  kept     $path - exists and was not created by this script" >&2
        return 0
    fi
    remove_managed "$path"
}

# Assemble one harness's rules file: the shared-core template with each
# <!-- agent-hub:fragment:<name> --> placeholder line replaced by that
# harness's fragment (<name>.md, complete section incl. heading). Returns
# non-zero on a missing fragment or a leftover placeholder, so a destination
# is never written half-rendered. LF-only output so the sh and PowerShell
# renderings are byte-identical.
render_rules_file() { # $1 = harness, $2 = output path
    local harness="$1" out="$2" line frag frag_text
    [[ -f "$template_agents" ]] || return 1
    : > "$out"
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ "$line" =~ ^\<\!--\ agent-hub:fragment:([a-z-]+)\ --\>[[:space:]]*$ ]]; then
            frag="$fragments_dir/$harness/${BASH_REMATCH[1]}.md"
            if [[ ! -f "$frag" ]]; then
                echo "  rules fragment not found: $frag" >&2
                return 1
            fi
            frag_text="$(awk '{ while (length($0) > 0 && substr($0, length($0)) == sprintf("%c", 13)) $0 = substr($0, 1, length($0) - 1) } { lines[NR] = $0 } END { n = NR; while (n > 0 && lines[n] == "") n--; if (n == 0) exit 1; for (i = 1; i <= n; i++) print lines[i] }' "$frag")" || return 1
            printf '%s\n' "$frag_text"
        else
            printf '%s\n' "$line"
        fi
    done < "$template_agents" > "$out" || return 1
    if grep -qF 'agent-hub:fragment:' "$out"; then
        return 1
    fi
    printf '%s\n' "$marker" >> "$out"
}

install_project_agents() { # $1 = target project dir, $2 = file (default AGENTS.md), $3 = harness (default opencode)
    local dst="$1/${2:-AGENTS.md}" tmp fname="${2:-AGENTS.md}" harness="${3:-opencode}"
    if [[ ! -f "$template_agents" ]]; then
        echo "  skipped  project $fname - template not found: $template_agents" >&2
        return 0
    fi
    # Project AGENTS.md is the OpenCode rendering; CLAUDE.md (when Claude is
    # selected) is the Claude rendering. Claude reads CLAUDE.md preferentially.
    tmp="$(mktemp)"
    if ! render_rules_file "$harness" "$tmp"; then
        echo "  skipped  project $fname - could not render $harness rules" >&2
        rm -f "$tmp"
        return 1
    fi
    if [[ -f "$dst" ]]; then
        if cmp -s "$dst" "$tmp"; then
            cp "$tmp" "$dst"
            echo "  refreshed $dst"
        else
            echo "  skipped  $dst - exists and differs from the rendered rules (merge the template version into it if you want it)" >&2
        fi
        rm -f "$tmp"
        return 0
    fi
    cp "$tmp" "$dst"
    rm -f "$tmp"
    echo "  installed $dst"
}

remove_project_agents() { # $1 = target project dir, $2 = file (default AGENTS.md), $3 = harness (default opencode)
    local dst="$1/${2:-AGENTS.md}" tmp harness="${3:-opencode}"
    [[ -f "$dst" && -f "$template_agents" ]] || return 0
    tmp="$(mktemp)"
    if ! render_rules_file "$harness" "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    if cmp -s "$dst" "$tmp"; then
        rm "$dst"
        echo "  removed  $dst"
    else
        echo "  kept     $dst - differs from the rendered rules" >&2
    fi
    rm -f "$tmp"
}

echo "Setup: scope=$scope mode=$mode target=$target_dir"
if [[ "$clean" == "1" ]]; then
    echo "Cleaning managed entries from $target_dir"
else
    mkdir -p "$target_dir"
fi

count=0
for src in "$skills_dir"/*/; do
    [[ -f "$src/SKILL.md" ]] || continue
    name="$(basename "$src")"
    dst="$target_dir/$name"

    if [[ "$clean" == "1" ]]; then
        remove_managed "$dst"
        continue
    fi

    if [[ "$mode" == "link" && -L "$dst" && -f "$dst/SKILL.md" ]]; then
        echo "  linked   $name (already current)"
        count=$((count + 1))
        continue
    fi

    remove_managed "$dst"
    if [[ "$mode" == "link" ]]; then
        src_abs="$(cd "$src" && pwd)"
        ln -s "$src_abs" "$dst"
        echo "  linked   $name -> $src_abs"
    else
        mkdir -p "$dst"
        cp -R "$src". "$dst"/
        echo "  copied   $name"
    fi
    count=$((count + 1))
done

if [[ "$count" == "0" && "$clean" == "0" ]]; then
    echo "error: no skills found in $skills_dir" >&2
    exit 1
fi

if [[ "$clean" == "1" ]]; then
    rmdir "$target_dir" 2>/dev/null || true
    if [[ "$scope" == "local" ]]; then
        rmdir "$local_target/.agents" 2>/dev/null || true
    fi
    echo "Done: cleaned managed entries from $target_dir"
else
    echo "Done: $count skills installed to $target_dir ($mode)."
    echo "Restart any running agent session to pick them up."
fi

# Claude skills: same copy/link semantics as the shared target, strict ownership.
install_claude_skills=0
[[ $skip_claude_rules == "0" ]] && install_claude_skills=1
if [[ $install_claude_skills == "1" ]]; then
    claude_target_dir="$(claude_skills_target_dir)"
    echo "Setup: Claude Code skills target=$claude_target_dir"
    if [[ "$clean" != "1" ]]; then mkdir -p "$claude_target_dir"; fi
    claude_count=0
    for src in "$skills_dir"/*/; do
        [[ -f "$src/SKILL.md" ]] || continue
        name="$(basename "$src")"
        dst="$claude_target_dir/$name"
        src_clean="${src%/}"
        if [[ "$clean" == "1" ]]; then
            remove_managed_claude_skill "$dst" "$src_clean"
            continue
        fi
        if [[ "$mode" == "link" && -L "$dst" && -f "$dst/SKILL.md" ]] && claude_skill_ours "$dst" "$src_clean"; then
            echo "  linked   $name (already current)"
            claude_count=$((claude_count + 1))
            continue
        fi
        if ! claude_skill_ours "$dst" "$src_clean"; then
            echo "  skipped  $dst - exists and was not created by this script (back it up and remove it first to replace it)" >&2
            continue
        fi
        remove_managed "$dst"
        if [[ "$mode" == "link" ]]; then
            src_abs="$(cd "$src" && pwd)"
            ln -s "$src_abs" "$dst"
            echo "  linked   $name -> $src_abs"
        else
            mkdir -p "$dst"
            cp -R "$src". "$dst"/
            echo "  copied   $name"
        fi
        claude_count=$((claude_count + 1))
    done
    if [[ "$clean" == "1" ]]; then
        rmdir "$claude_target_dir" 2>/dev/null || true
        echo "Done: cleaned managed Claude Code skills from $claude_target_dir"
    else
        echo "Done: $claude_count skills installed to $claude_target_dir (Claude Code) ($mode)."
    fi
fi

if [[ "$scope" == "local" ]]; then
    if [[ "$clean" == "1" ]]; then
        remove_project_agents "$local_target"
        [[ $skip_claude_rules == "0" ]] && remove_project_agents "$local_target" "CLAUDE.md" "claude"
    else
        install_project_agents "$local_target"
        [[ $skip_claude_rules == "0" ]] && install_project_agents "$local_target" "CLAUDE.md" "claude"
    fi
fi

# --- Always-on rules (always installed) --------------------------------------
#
# Skills discovery is not intent mapping: OpenCode and VS Code Copilot
# discover ~/.agents/skills and Claude Code discovers ~/.claude/skills on
# their own, but none forces the discipline of
# loading a matching skill before work starts. Each harness has exactly one
# always-on user-level file that can supply that nudge:
#
#   OpenCode  ~/.config/opencode/AGENTS.md          (combined into every session)
#   Copilot   ~/.copilot/copilot-instructions.md    (Agent Host personal, every repository;
#                                                    VS Code Local agent uses profile storage instead)
#   Claude    ~/.claude/CLAUDE.md                   (user instructions, every project)
#
# All three files are installed by default. Each is rendered per harness from
# setup/AGENTS.md (shared core + fragment placeholders) plus that harness's
# setup/fragments/<harness>/ sections (the same rendering local scope
# installs at a project root), so the full skill discipline - invoke-first rule, tool
# mapping, subagent guard - is always on, in that harness's own
# tool vocabulary.
# Ownership for refresh/--clean: a file is ours when it still matches the
# rendered rules for its harness, or when it carries the managed marker
# (the marker covers files written by earlier versions of this script). An
# existing file that differs and has no marker is never overwritten. Plain
# Markdown, no frontmatter required for these always-on files (frontmatter
# is only for *.instructions.md).


install_rules_file() { # $1 = destination path, $2 = harness (rendered, not a plain copy)
    local dst="$1" harness="$2" tmp
    if [[ ! -f "$template_agents" ]]; then
        echo "  skipped  $dst - template not found: $template_agents" >&2
        return 0
    fi
    mkdir -p "$(dirname "$dst")"
    tmp="$(mktemp)"
    if ! render_rules_file "$harness" "$tmp"; then
        echo "  skipped  $dst - could not render $harness rules" >&2
        rm -f "$tmp"
        return 1
    fi
    if [[ -f "$dst" ]] && ! cmp -s "$dst" "$tmp" && ! grep -qF "$marker" "$dst" 2>/dev/null; then
        echo "  skipped  $dst - exists and was not created by this script (back it up and remove it first to replace it)" >&2
        rm -f "$tmp"
        return 0
    fi
    cp "$tmp" "$dst"
    rm -f "$tmp"
    echo "  installed $dst"
}

remove_rules_file() { # $1 = destination path, $2 = harness
    local dst="$1" harness="$2" tmp
    [[ -f "$dst" ]] || return 0
    if grep -qF "$marker" "$dst" 2>/dev/null; then
        rm "$dst"
        echo "  removed  $dst"
        return 0
    fi
    tmp="$(mktemp)"
    if ! render_rules_file "$harness" "$tmp"; then
        echo "  kept     $dst - could not render $harness rules" >&2
        rm -f "$tmp"
        return 1
    fi
    if cmp -s "$dst" "$tmp" || grep -qF "$marker" "$dst" 2>/dev/null; then
        rm "$dst"
        echo "  removed  $dst"
    else
        echo "  kept     $dst - differs from the rendered rules" >&2
    fi
    rm -f "$tmp"
}

install_opencode_rules=1
install_copilot_rules=1
install_claude_rules=1
if [[ $skip_opencode_rules == "1" ]]; then install_opencode_rules=0; fi
if [[ $skip_copilot_rules == "1" ]]; then install_copilot_rules=0; fi
if [[ $skip_claude_rules == "1" ]]; then install_claude_rules=0; fi
if [[ "$scope" != "global" ]]; then install_opencode_rules=0; install_copilot_rules=0; install_claude_rules=0; fi

local_scope_note="Local scope: user-level rules files not touched (project AGENTS.md/CLAUDE.md installed at the target instead)."

if [[ $install_opencode_rules == "1" || $install_copilot_rules == "1" || $install_claude_rules == "1" ]]; then
    if [[ $clean == "1" ]]; then
        echo "Cleaning always-on rules files"
    else
        echo "Installing always-on rules files"
    fi
    if [[ $clean != "1" ]]; then
        tmp_check="$(mktemp)"
        if [[ $install_opencode_rules == "1" ]]; then render_rules_file 'opencode' "$tmp_check" || exit 1; fi
        if [[ $install_copilot_rules == "1" ]]; then render_rules_file 'copilot' "$tmp_check" || exit 1; fi
        if [[ $install_claude_rules == "1" ]]; then render_rules_file 'claude' "$tmp_check" || exit 1; fi
        rm -f "$tmp_check"
    fi
    if [[ $install_opencode_rules == "1" ]]; then
        if [[ $clean == "1" ]]; then remove_rules_file "$HOME/.config/opencode/AGENTS.md" 'opencode'
        else install_rules_file "$HOME/.config/opencode/AGENTS.md" 'opencode'; fi
    fi
    if [[ $install_copilot_rules == "1" ]]; then
        if [[ $clean == "1" ]]; then remove_rules_file "$HOME/.copilot/copilot-instructions.md" 'copilot'
        else install_rules_file "$HOME/.copilot/copilot-instructions.md" 'copilot'; fi
    fi
    if [[ $install_claude_rules == "1" ]]; then
        if [[ $clean == "1" ]]; then remove_rules_file "$HOME/.claude/CLAUDE.md" 'claude'
        else install_rules_file "$HOME/.claude/CLAUDE.md" 'claude'; fi
    fi
elif [[ "$scope" != "global" ]]; then
    echo "  $local_scope_note"
fi

# --- Agents (OpenCode + Copilot + Claude) ---------------------------------------
#
# Canonical agents live in agents/<id>.md (OpenCode format: description +
# mode: subagent + optional permissions). Each is installed per the harness
# answer already given above (no new question).
#
#   Global scope: OpenCode ~/.config/opencode/agents/<id>.md (verbatim),
#                 Copilot  ~/.copilot/agents/<id>.agent.md (converted), and
#                 Claude   ~/.claude/agents/<id>.md (converted).
#   Local scope:  OpenCode <target>/.opencode/agents/<id>.md (verbatim),
#                 Copilot  <target>/.github/agents/<id>.agent.md (converted), and
#                 Claude   <target>/.claude/agents/<id>.md (converted).
#
# The Copilot copy keeps `description` and gains a `tools:` array (architect
# gets read/search/edit since it drafts proposals; the read-only reviewers
# get read/search - `search` covers both text and file search; `grep` is not
# a Copilot tool alias). The Claude copy keeps the slug `name` and
# `description`, gains a `tools:` list (architect gets Edit/Write; reviewers
# get Read/Grep/Glob/Bash plus `disallowedTools: Edit, Write`). Both drop
# the OpenCode-only `mode`/`permissions` keys; the body is unchanged.
#
# Installed file copies carry the managed marker (<!-- agent-hub:managed -->)
# as an HTML comment line right after the frontmatter, so refresh and --clean
# can prove ownership: an existing file without the marker is never
# overwritten or deleted. Link mode installs OpenCode copies as symlinks
# instead (the link itself is proof of ownership); Copilot copies are always
# written files because conversion changes the bytes, so a link to the source
# could not carry the converted frontmatter.

agents_dir="$repo_root/agents"

install_opencode_agents=1
install_copilot_agents=1
install_claude_agents=1
if [[ $skip_opencode_rules == "1" ]]; then install_opencode_agents=0; fi
if [[ $skip_copilot_rules == "1" ]]; then install_copilot_agents=0; fi
if [[ $skip_claude_rules == "1" ]]; then install_claude_agents=0; fi

if [[ "$scope" == "global" ]]; then
    opencode_agents_dir="$HOME/.config/opencode/agents"
    copilot_agents_dir="$HOME/.copilot/agents"
    claude_agents_dir="$HOME/.claude/agents"
else
    opencode_agents_dir="$local_target/.opencode/agents"
    copilot_agents_dir="$local_target/.github/agents"
    claude_agents_dir="$local_target/.claude/agents"
fi

agent_tools_for() { # $1 = agent id -> Copilot tools array for the converted copy
    if [[ "$1" == "architect" ]]; then
        echo "['read', 'search', 'edit']"
    else
        echo "['read', 'search']"
    fi
}

agent_tools_for_claude() { # $1 = agent id -> Claude tools list for the converted copy
    if [[ "$1" == "architect" ]]; then
        echo "Read, Grep, Glob, Edit, Write"
    else
        echo "Read, Grep, Glob, Bash"
    fi
}

agent_description() { # $1 = src file -> value of the description: frontmatter line
    awk '/^description: */ { sub(/^description: */, ""); print; exit }' "$1"
}

agent_body() { # $1 = src file -> everything after the closing --- frontmatter line
    # Only the leading frontmatter counts: a body line of exactly --- (e.g. a
    # Markdown rule) must be kept. Files without leading frontmatter pass
    # through unchanged.
    awk 'NR==1 { if ($0 != "---") { nofm=1 } else { infm=1; next } } nofm { print; next } infm && $0=="---" { infm=0; next } infm { next } { print }' "$1"
}

is_managed_agent() { # $1 = path -> true when the path is a symlink or a marked file
    if [[ -L "$1" ]]; then return 0; fi
    if [[ -f "$1" ]] && grep -qF "$marker" "$1"; then return 0; fi
    return 1
}

write_opencode_agent() { # $1 = src, $2 = dst (copy mode: verbatim + marker after frontmatter)
    local src="$1" dst="$2"
    mkdir -p "$(dirname "$dst")"
    if [[ -d "$dst" && ! -L "$dst" ]]; then
        echo "  skipped  $dst - exists but is not a managed agent file" >&2
        return 0
    fi
    if [[ -f "$dst" && ! -L "$dst" ]] && ! grep -qF "$marker" "$dst"; then
        echo "  skipped  $dst - exists and was not created by this script (back it up and remove it first to replace it)" >&2
        return 0
    fi
    if [[ -L "$dst" ]]; then rm "$dst"; fi
    awk -v marker="$marker" 'NR==1 { if ($0 != "---") { nofm=1; print marker; print "" } print; next } nofm { print; next } c<1 && $0=="---" { print; print marker; c++; next } 1' "$src" > "$dst"
    echo "  installed $dst"
}

write_copilot_agent() { # $1 = src, $2 = dst (always a converted file copy)
    local src="$1" dst="$2" id desc tools
    id="$(basename "$src" .md)"
    mkdir -p "$(dirname "$dst")"
    if [[ -d "$dst" && ! -L "$dst" ]]; then
        echo "  skipped  $dst - exists but is not a managed agent file" >&2
        return 0
    fi
    if [[ -f "$dst" && ! -L "$dst" ]] && ! grep -qF "$marker" "$dst"; then
        echo "  skipped  $dst - exists and was not created by this script (back it up and remove it first to replace it)" >&2
        return 0
    fi
    if [[ -L "$dst" ]]; then rm "$dst"; fi
    desc="$(agent_description "$src")"
    if [[ -z "$desc" ]]; then
        echo "error: agent has no description frontmatter: $src" >&2
        exit 1
    fi
    tools="$(agent_tools_for "$id")"
    {
        printf -- '---\n'
        printf 'description: %s\n' "$desc"
        printf 'tools: %s\n' "$tools"
        printf -- '---\n'
        printf '%s\n' "$marker"
        agent_body "$src"
    } > "$dst"
    echo "  installed $dst"
}

write_claude_agent() { # $1 = src, $2 = dst (always a converted file copy)
    local src="$1" dst="$2" id desc tools
    id="$(basename "$src" .md)"
    mkdir -p "$(dirname "$dst")"
    if [[ -d "$dst" && ! -L "$dst" ]]; then
        echo "  skipped  $dst - exists but is not a managed agent file" >&2
        return 0
    fi
    if [[ -f "$dst" && ! -L "$dst" ]] && ! grep -qF "$marker" "$dst"; then
        echo "  skipped  $dst - exists and was not created by this script (back it up and remove it first to replace it)" >&2
        return 0
    fi
    if [[ -L "$dst" ]]; then rm "$dst"; fi
    desc="$(agent_description "$src")"
    if [[ -z "$desc" ]]; then
        echo "error: agent has no description frontmatter: $src" >&2
        exit 1
    fi
    tools="$(agent_tools_for_claude "$id")"
    {
        printf -- '---\n'
        printf 'name: %s\n' "$id"
        printf 'description: %s\n' "$desc"
        printf 'tools: %s\n' "$tools"
        if [[ "$id" != "architect" ]]; then printf 'disallowedTools: Edit, Write\n'; fi
        printf -- '---\n'
        printf '%s\n' "$marker"
        agent_body "$src"
    } > "$dst"
    echo "  installed $dst"
}

agent_count=0
if [[ $install_opencode_agents == "1" || $install_copilot_agents == "1" || $install_claude_agents == "1" ]]; then
    [[ -d "$agents_dir" ]] || { echo "error: agents directory not found: $agents_dir" >&2; exit 1; }
    if [[ "$clean" == "1" ]]; then
        echo "Cleaning managed agents"
    else
        echo "Installing agents"
    fi
    if [[ "$clean" == "0" ]]; then
        agent_srcs=( "$agents_dir"/*.md )
        if [[ ${#agent_srcs[@]} -eq 0 ]] || [[ ${#agent_srcs[@]} -eq 1 && ! -f "${agent_srcs[0]:-}" ]]; then
            echo "error: no agents found in $agents_dir" >&2
            exit 1
        fi
    fi
    for src in "$agents_dir"/*.md; do
        [[ -f "$src" ]] || continue
        id="$(basename "$src" .md)"
        if [[ $install_opencode_agents == "1" ]]; then
            dst="$opencode_agents_dir/$id.md"
            if [[ "$clean" == "1" ]]; then
                remove_managed "$dst"
            elif [[ "$mode" == "link" && -L "$dst" && -e "$dst" ]]; then
                echo "  linked   $dst (already current)"
                agent_count=$((agent_count + 1))
            elif [[ "$mode" == "link" ]]; then
                remove_managed "$dst"
                if [[ -e "$dst" || -L "$dst" ]]; then
                    echo "  skipped  $dst - exists and was not created by this script" >&2
                else
                    mkdir -p "$(dirname "$dst")"
                    ln -s "$src" "$dst"
                    echo "  linked   $dst -> $src"
                    agent_count=$((agent_count + 1))
                fi
            else
                write_opencode_agent "$src" "$dst"
                if is_managed_agent "$dst"; then agent_count=$((agent_count + 1)); fi
            fi
        fi
        if [[ $install_copilot_agents == "1" ]]; then
            dst="$copilot_agents_dir/$id.agent.md"
            if [[ "$clean" == "1" ]]; then
                remove_managed "$dst"
            else
                write_copilot_agent "$src" "$dst"
                if is_managed_agent "$dst"; then agent_count=$((agent_count + 1)); fi
            fi
        fi
        if [[ $install_claude_agents == "1" ]]; then
            dst="$claude_agents_dir/$id.md"
            if [[ "$clean" == "1" ]]; then
                remove_managed "$dst"
            else
                write_claude_agent "$src" "$dst"
                if is_managed_agent "$dst"; then agent_count=$((agent_count + 1)); fi
            fi
        fi
    done
    if [[ "$clean" == "1" ]]; then
        if [[ $install_opencode_agents == "1" ]]; then rmdir "$opencode_agents_dir" 2>/dev/null || true; fi
        if [[ $install_copilot_agents == "1" ]]; then rmdir "$copilot_agents_dir" 2>/dev/null || true; fi
        if [[ $install_claude_agents == "1" ]]; then rmdir "$claude_agents_dir" 2>/dev/null || true; fi
        echo "Done: cleaned managed agents"
    else
        echo "Done: $agent_count agent files installed ($mode)."
    fi
fi
