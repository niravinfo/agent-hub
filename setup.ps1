#Requires -Version 5.1
<#
.SYNOPSIS
    Installs this repo's skills and agents into agent discovery locations.

.DESCRIPTION
    Populates a skills discovery location from ./skills. OpenCode and
    VS Code Copilot both auto-discover ~/.agents/skills and .agents/skills,
    so either scope works with zero configuration. Claude Code does not
    discover that shared directory, so Claude-selected runs also install
    skills into ~/.claude/skills (global) or <project>/.claude/skills (local).

    Default scope is global (~/.agents/skills): the skills become available
    in every project for the current user. Use -Scope local to install into
    this repo only (.agents/skills, which is gitignored).

    Default mode is copy. Use -Mode link for a junction so edits to
    ./skills apply immediately (directory junctions on Windows need no
    admin rights or Developer Mode, unlike symlinks).

    The script is idempotent: re-running refreshes copies and recreates
    missing links. -Clean removes only entries it can prove are its own.

    Interactive by default: on a real console a bare ./setup.ps1 drives an
    arrow-key wizard - what to do (install or clean), which harnesses to
    configure (OpenCode, Copilot and/or Claude checkboxes; at least one), how to
    install skills (copy or link), and where (global or local scope). It then
    prints a summary and asks to proceed before changing anything. Pass any
    flag explicitly to skip its question; -Yes answers everything with
    defaults (automation/CI).

.PARAMETER Scope
    global (default) - ~/.agents/skills, all projects for this user
    local            - .agents/skills plus a rendered AGENTS.md copy inside one
                       project folder (you are asked for the path; this repo
                       is the default), plus a rendered CLAUDE.md when Claude
                       is selected. User-level rules files are skipped.

.PARAMETER Mode
    copy (default) - copy skill directories
    link           - directory junction per skill

.PARAMETER Clean
    Unlink / remove the entries this script manages from the target.
    Offered as a menu choice in interactive mode too.

.PARAMETER Interactive
    Force the guided menu even if flags were passed. Errors when no console
    is attached (pass flags explicitly instead).

.PARAMETER Yes
    Answer every menu question with its default (all harnesses, copy,
    global scope). For automation and CI. Alias: -NonInteractive.

    Rules files are rendered per harness from setup/AGENTS.md plus
    setup/fragments/<harness>/. A file that differs from the rendered
    rules is left alone (unless it carries the managed marker); -Clean
    removes only our copies.

.PARAMETER SkipClaude
    Skip Claude Code rules, skills, and agents. Non-interactive runs include
    Claude by default, so pass this to opt out in automation.

.EXAMPLE
    ./setup.ps1
.EXAMPLE
    ./setup.ps1 -Mode link
.EXAMPLE
    ./setup.ps1 -Scope local -Mode link
.EXAMPLE
    ./setup.ps1 -Clean
.EXAMPLE
    ./setup.ps1 -Yes
#>
[CmdletBinding()]
param(
    [ValidateSet('global', 'local')]
    [string]$Scope = 'global',

    [ValidateSet('copy', 'link')]
    [string]$Mode = 'copy',

    [switch]$Clean,

    [switch]$Interactive,

    [Alias('NonInteractive')]
    [switch]$Yes,

    [switch]$SkipClaude
)

$ErrorActionPreference = 'Stop'

function Test-CanPrompt {
    try {
        return [Environment]::UserInteractive -and (-not [Console]::IsInputRedirected) -and (-not [Console]::IsOutputRedirected)
    }
    catch { return $false }
}

# The interactive wizard is the shared, dependency-free arrow-key layer; it
# draws with Write-Host and returns the chosen value.
. (Join-Path $PSScriptRoot 'lib/tui.ps1')

$canPrompt = Test-CanPrompt
if ($Interactive -and $Yes) {
    throw "Cannot combine -Interactive with -Yes/-NonInteractive."
}
if ($Interactive -and -not $canPrompt) {
    throw "Interactive mode requested (-Interactive) but no console is attached. Run in a terminal or pass flags explicitly."
}
$quiet = $Yes -or (-not $canPrompt -and -not $Interactive)

$RepoRoot  = $PSScriptRoot
$SkillsDir = Join-Path $RepoRoot 'skills'
# Default local target (mirrors setup.sh): a quiet/non-interactive local run
# installs into the repo itself; the interactive prompt below may override it.
$LocalTarget = $RepoRoot

# Where skills land for the current scope. The wizard's summary and the
# install/clean block below must agree, so both read the target from here.
function Get-TargetDir {
    if ($Scope -eq 'global') { return (Join-Path $HOME '.agents\skills') }
    return (Join-Path $LocalTarget '.agents\skills')
}

$skipOpenCodeRules = $false
$skipCopilotRules = $false
$skipClaudeRules = [bool]$SkipClaude
if (-not $quiet) {
    Initialize-Tui
    try {
        if (-not $PSBoundParameters.ContainsKey('Clean')) {
            $action = Show-TuiMenu -Title "What do you want to do?" -Options @('Install skills', 'Clean up installed files') -Default 0
            if ($action -eq 1) { $Clean = $true }
        }
        $harnessTitle = if ($Clean) { "Which rules files apply?" } else { "Which harness do you want to configure?" }
        # Checkboxes, not a 'Both' entry: the widget refuses an all-off answer,
        # so the old one-of-three menu becomes a pair of skip flags.
        $chosen = Show-TuiMulti -Title $harnessTitle -Options @('OpenCode', 'Copilot', 'Claude') -Default @($true, $true, (-not $SkipClaude))
        $skipOpenCodeRules = -not $chosen[0]
        $skipCopilotRules = -not $chosen[1]
        if (-not $SkipClaude) { $skipClaudeRules = -not $chosen[2] }
        if (-not $Clean -and -not $PSBoundParameters.ContainsKey('Mode')) {
            $modeChoice = Show-TuiMenu -Title "How should skill files be installed?" -Options @('Copy (safe snapshot; re-run to refresh)', 'Link shortcut (junction; edits apply immediately)') -Default 0
            if ($modeChoice -eq 1) { $Mode = 'link' }
        }
        if (-not $PSBoundParameters.ContainsKey('Scope')) {
            $scopeChoice = Show-TuiMenu -Title "Where should skills be installed?" -Options @('Global (~/.agents/skills, every project)', 'Local (a single project folder)') -Default 0
            if ($scopeChoice -eq 1) { $Scope = 'local' }
        }
        $LocalTarget = $RepoRoot
        if ($Scope -eq 'local') {
            while ($true) {
                $answer = Read-TuiInput -Title "Target project path" -Default $RepoRoot
                if ([string]::IsNullOrWhiteSpace($answer)) { break }
                $candidate = $answer.Trim()
                if (-not [System.IO.Path]::IsPathRooted($candidate)) {
                    $candidate = Join-Path $RepoRoot $candidate
                }
                try { $candidate = [System.IO.Path]::GetFullPath($candidate) } catch { $candidate = $null }
                if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Container)) { $LocalTarget = $candidate; break }
                Write-Host "  Directory not found. Enter an existing folder or empty for default."
            }
        }

        # Summary + confirm: the wizard is the only place that knows every
        # answer, so it is the last chance to catch a wrong scope before
        # anything is written.
        $TargetDir = Get-TargetDir
        $harnessNames = @()
        if (-not $skipOpenCodeRules) { $harnessNames += 'OpenCode' }
        if (-not $skipCopilotRules) { $harnessNames += 'Copilot' }
        if (-not $skipClaudeRules) { $harnessNames += 'Claude' }
        $harness = $harnessNames -join ' + '
        $actionLabel = if ($Clean) { 'Clean' } else { 'Install' }
        $rulesTargets = @()
        $agentsTargets = @()
        if ($Scope -eq 'global') {
            if (-not $skipOpenCodeRules) {
                $rulesTargets += Join-Path $HOME '.config\opencode\AGENTS.md'
                $agentsTargets += Join-Path $HOME '.config\opencode\agents'
            }
            if (-not $skipCopilotRules) {
                $rulesTargets += Join-Path $HOME '.copilot\copilot-instructions.md'
                $agentsTargets += Join-Path $HOME '.copilot\agents'
            }
            if (-not $skipClaudeRules) {
                $rulesTargets += Join-Path $HOME '.claude\CLAUDE.md'
                $agentsTargets += Join-Path $HOME '.claude\agents'
            }
        }
        else {
            $rulesTargets += Join-Path $LocalTarget 'AGENTS.md'
            if (-not $skipOpenCodeRules) { $agentsTargets += Join-Path $LocalTarget '.opencode\agents' }
            if (-not $skipCopilotRules) { $agentsTargets += Join-Path $LocalTarget '.github\agents' }
            if (-not $skipClaudeRules) {
                $rulesTargets += Join-Path $LocalTarget 'CLAUDE.md'
                $agentsTargets += Join-Path $LocalTarget '.claude\agents'
            }
        }

        $skillsDisplay = $TargetDir
        if (-not $skipClaudeRules) {
            $claudeSkillsPreview = if ($Scope -eq 'global') { Join-Path $HOME '.claude\skills' } else { Join-Path $LocalTarget '.claude\skills' }
            $skillsDisplay = "$TargetDir, $claudeSkillsPreview"
        }
        Write-TuiBanner -Title "Setup summary"
        Write-Host ("  action   {0}" -f $actionLabel)
        Write-Host ("  harness  {0}" -f $harness)
        Write-Host ("  mode     {0}" -f $Mode)
        Write-Host ("  scope    {0}" -f $Scope)
        Write-Host ("  skills   {0}" -f $skillsDisplay)
        Write-Host ("  rules    {0}" -f ($rulesTargets -join ', '))
        Write-Host ("  agents   {0}" -f ($agentsTargets -join ', '))
        if (-not (Read-TuiConfirm -Question "Proceed?")) {
            Write-Host "nothing was changed"
            return
        }
    }
    finally { Restore-Tui }
}

$TargetDir = Get-TargetDir
$ClaudeSkillsTargetDir = if ($Scope -eq 'global') { Join-Path $HOME '.claude\skills' } else { Join-Path $LocalTarget '.claude\skills' }
$TemplateAgents = Join-Path $RepoRoot 'setup\AGENTS.md'
$FragmentsDir = Join-Path $RepoRoot 'setup\fragments'

function Test-IsLink {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force
    return ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
}

function Remove-ManagedEntry {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }

    if (Test-IsLink $Path) {
        # rmdir removes the junction itself; it never follows it to the target.
        & cmd.exe /c rmdir "`"$Path`"" | Out-Null
        Write-Host "  unlinked $Path"
        return
    }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer) {
        if (Test-Path -LiteralPath (Join-Path $Path 'SKILL.md')) {
            [System.IO.Directory]::Delete($Path, $true)
            Write-Host "  removed  $Path"
        }
        else {
            Write-Warning "skipped $Path - exists but is not a managed skill directory"
        }
    }
    else {
        $item.Delete()
        Write-Host "  removed  $Path"
    }
}

# Claude reads skills from ~/.claude/skills (global) or <project>/.claude/skills,
# not the shared ~/.agents/skills. That directory is pre-existing user territory,
# so a Claude skill destination counts as ours only when it is a link/junction
# to our source, or a directory whose SKILL.md is byte-identical to the source.
# Anything else is left untouched with a warning (install and -Clean alike).
function Test-ClaudeSkillOurs {
    param([string]$Dst, [string]$Src)
    $item = Get-Item -LiteralPath $Dst -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $true }
    if (Test-IsLink $Dst) {
        $targets = @($item.Target)
        return ($targets -contains $Src)
    }
    if (-not $item.PSIsContainer) { return $false }
    $dstSkill = Join-Path $Dst 'SKILL.md'
    $srcSkill = Join-Path $Src 'SKILL.md'
    if (-not (Test-Path -LiteralPath $dstSkill)) { return $false }
    $dstText = Get-Content -LiteralPath $dstSkill -Raw -Encoding UTF8
    $srcText = Get-Content -LiteralPath $srcSkill -Raw -Encoding UTF8
    return ($dstText -ceq $srcText)
}

function Remove-ManagedClaudeSkill {
    param([string]$Dst, [string]$Src)
    $item = Get-Item -LiteralPath $Dst -Force -ErrorAction SilentlyContinue
    if (-not $item) { return }
    if (-not (Test-ClaudeSkillOurs $Dst $Src)) {
        Write-Warning "kept $Dst - exists and was not created by this script"
        return
    }
    Remove-ManagedEntry $Dst
}

if (-not (Test-Path -LiteralPath $SkillsDir)) {
    throw "skills directory not found: $SkillsDir (run the script from inside the repo)"
}

$skillNames = Get-ChildItem -LiteralPath $SkillsDir -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
    Select-Object -ExpandProperty Name

if (-not $skillNames) {
    throw "no skills found in $SkillsDir"
}

Write-Host "Setup: scope=$Scope mode=$Mode target=$TargetDir"
if ($Clean) { Write-Host "Cleaning managed entries from $TargetDir" }
else { New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null }

$count = 0
foreach ($name in $skillNames) {
    $src = Join-Path $SkillsDir $name
    $dst = Join-Path $TargetDir $name

    if ($Clean) {
        Remove-ManagedEntry $dst
        continue
    }

    if ($Mode -eq 'link') {
        $existing = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
        if ($existing -and (Test-IsLink $dst) -and (Test-Path -LiteralPath (Join-Path $dst 'SKILL.md'))) {
            Write-Host "  linked   $name (already current)"
            $count++
            continue
        }
    }

    Remove-ManagedEntry $dst
    if ($Mode -eq 'link') {
        New-Item -ItemType Junction -Path $dst -Target $src | Out-Null
        Write-Host "  linked   $name -> $src"
    }
    else {
        Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
        Write-Host "  copied   $name"
    }
    $count++
}

if ($Clean) {
    $leftover = @(Get-ChildItem -LiteralPath $TargetDir -Force -ErrorAction SilentlyContinue)
    if ($leftover.Count -eq 0) {
        Remove-Item -LiteralPath $TargetDir -Force -ErrorAction SilentlyContinue
        Write-Host "Removed empty $TargetDir"
        $parentDir = Split-Path -Parent $TargetDir
        $parentLeftover = @(Get-ChildItem -LiteralPath $parentDir -Force -ErrorAction SilentlyContinue)
        if ($Scope -eq 'local' -and $parentLeftover.Count -eq 0 -and (Split-Path -Leaf $parentDir) -eq '.agents') {
            Remove-Item -LiteralPath $parentDir -Force -ErrorAction SilentlyContinue
            Write-Host "Removed empty $parentDir"
        }
    }
    Write-Host "Done: cleaned $($skillNames.Count) managed entries from $TargetDir"
}
else {
    Write-Host "Done: $count skills installed to $TargetDir ($Mode)."
    if ($Scope -eq 'global') {
        Write-Host "They are now available in every project for this user. Restart any running agent session to pick them up."
    }
    else {
        Write-Host "They are now available at the target project only. Restart any running agent session to pick them up."
    }
}

# Claude skills: same copy/link semantics as the shared target above, but with
# strict ownership (see Test-ClaudeSkillOurs) because ~/.claude/skills may
# already hold the user's own skills.
$installClaudeSkills = -not $skipClaudeRules
if ($installClaudeSkills) {
    Write-Host "Setup: Claude Code skills target=$ClaudeSkillsTargetDir"
    if (-not $Clean) { New-Item -ItemType Directory -Path $ClaudeSkillsTargetDir -Force | Out-Null }
    $claudeSkillCount = 0
    foreach ($name in $skillNames) {
        $src = Join-Path $SkillsDir $name
        $dst = Join-Path $ClaudeSkillsTargetDir $name
        if ($Clean) {
            Remove-ManagedClaudeSkill $dst $src
            continue
        }
        if ($Mode -eq 'link') {
            $existing = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
            if ($existing -and (Test-IsLink $dst) -and (Test-ClaudeSkillOurs $dst $src) -and (Test-Path -LiteralPath (Join-Path $dst 'SKILL.md'))) {
                Write-Host "  linked   $name (already current)"
                $claudeSkillCount++
                continue
            }
        }
        if (-not (Test-ClaudeSkillOurs $dst $src)) {
            Write-Warning "skipped $dst - exists and was not created by this script (back it up and remove it first to replace it)"
            continue
        }
        Remove-ManagedEntry $dst
        if ($Mode -eq 'link') {
            New-Item -ItemType Junction -Path $dst -Target $src | Out-Null
            Write-Host "  linked   $name -> $src"
        }
        else {
            Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
            Write-Host "  copied   $name"
        }
        $claudeSkillCount++
    }
    if ($Clean) {
        $claudeLeftover = @(Get-ChildItem -LiteralPath $ClaudeSkillsTargetDir -Force -ErrorAction SilentlyContinue)
        if ($claudeLeftover.Count -eq 0) {
            Remove-Item -LiteralPath $ClaudeSkillsTargetDir -Force -ErrorAction SilentlyContinue
            Write-Host "Removed empty $ClaudeSkillsTargetDir"
        }
        Write-Host "Done: cleaned $($skillNames.Count) managed entries from $ClaudeSkillsTargetDir (Claude Code)"
    }
    else {
        Write-Host "Done: $claudeSkillCount skills installed to $ClaudeSkillsTargetDir (Claude Code) ($Mode)."
    }
}

# --- Always-on rules (always installed) -------------------------------------
#
# Skills discovery is not intent mapping: OpenCode and VS Code Copilot
# discover ~/.agents/skills and Claude Code discovers ~/.claude/skills on
# their own, but none forces the discipline of
# loading a matching skill before work starts. Each harness has exactly one
# always-on user-level file that can supply that nudge:
#
#   OpenCode  ~/.config/opencode/AGENTS.md          (combined into every session)
#   Copilot   ~/.copilot/copilot-instructions.md    (Agent Host personal, every repository;
#   Claude    ~/.claude/CLAUDE.md                   (user instructions, every project)
#                                                    VS Code Local agent uses profile storage instead)
#
# All three files are installed by default. Each is rendered per harness from
# setup/AGENTS.md (shared core + fragment placeholders) plus that harness's
# setup/fragments/<harness>/ sections (the same rendering local scope
# installs at a project root), so the full skill discipline - invoke-first rule, tool
# mapping, subagent guard - is always on, in that harness's own
# tool vocabulary.
# Ownership for refresh/-Clean: a file is ours when it still matches the
# rendered rules for its harness, or when it carries the managed marker
# (the marker covers files written by earlier versions of this script). An
# existing file that differs and has no marker is never overwritten. Plain
# Markdown, no frontmatter required for these always-on files (frontmatter
# is only for *.instructions.md).

$Marker = '<!-- agent-hub:managed -->'

# Assemble one harness's rules file: the shared-core template with each
# <!-- agent-hub:fragment:<name> --> placeholder line replaced by that
# harness's fragment (<name>.md, complete section incl. heading). Throws on a
# missing fragment or a leftover placeholder, so a destination is never
# written half-rendered. LF-only output (agents writers' precedent) so the
# PowerShell and sh renderings are byte-identical.
function Get-RenderedRules {
    param([string]$Harness)
    if (-not (Test-Path -LiteralPath $TemplateAgents)) {
        throw "rules template not found: $TemplateAgents"
    }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in @(Get-Content -LiteralPath $TemplateAgents -Encoding UTF8)) {
        if ($line -match '^<!-- agent-hub:fragment:([a-z-]+) -->\s*$') {
            $frag = Join-Path (Join-Path $FragmentsDir $Harness) "$($Matches[1]).md"
            if (-not (Test-Path -LiteralPath $frag)) {
                throw "rules fragment not found: $frag"
            }
            $fragLines = @(Get-Content -LiteralPath $frag -Encoding UTF8)
            $end = $fragLines.Count
            while ($end -gt 0 -and $fragLines[$end - 1] -match '^\s*$') { $end-- }
            if ($end -eq 0) { throw "rules fragment is empty: $frag" }
            for ($i = 0; $i -lt $end; $i++) { [void]$out.Add($fragLines[$i]) }
        }
        else {
            [void]$out.Add($line)
        }
    }
    if (@($out | Where-Object { $_ -match 'agent-hub:fragment:' }).Count -gt 0) {
        throw "unresolved fragment placeholder in rendered $Harness rules"
    }
    [void]$out.Add($Marker)
    return (($out -join "`n") + "`n")
}

function Install-RulesTarget {
    param([string]$Path, [string]$Harness)
    if (-not (Test-Path -LiteralPath $TemplateAgents)) {
        Write-Warning "skipped $Path - template not found: $TemplateAgents"
        return
    }
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $want = Get-RenderedRules $Harness
    if (Test-Path -LiteralPath $Path) {
        $existing = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        if ($existing -cne $want -and $existing -notlike "*$Marker*") {
            Write-Warning "skipped $Path - exists and was not created by this script (back it up and remove it first to replace it)"
            return
        }
        [System.IO.File]::WriteAllText($Path, $want)
        Write-Host "  installed $Path"
        return
    }
    [System.IO.File]::WriteAllText($Path, $want)
    Write-Host "  installed $Path"
}

function Remove-RulesTarget {
    param([string]$Path, [string]$Harness)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $existing = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ($existing -like "*$Marker*") {
        Remove-Item -LiteralPath $Path -Force
        Write-Host "  removed  $Path"
        return
    }
    $isRenderedCopy = $false
    if (Test-Path -LiteralPath $TemplateAgents) {
        $isRenderedCopy = $existing -ceq (Get-RenderedRules $Harness)
    }
    if ($isRenderedCopy -or $existing -like "*$Marker*") {
        Remove-Item -LiteralPath $Path -Force
        Write-Host "  removed  $Path"
        return
    }
    Write-Warning "kept $Path - differs from the rendered rules"
}

function Install-ProjectAgents {
    param([string]$Target, [string]$FileName = 'AGENTS.md', [string]$Harness = 'opencode')
    $dst = Join-Path $Target $FileName
    if (-not (Test-Path -LiteralPath $TemplateAgents)) {
        Write-Warning "template not found: $TemplateAgents - skipping project $FileName"
        return
    }
    # The project AGENTS.md is the OpenCode rendering; CLAUDE.md (when Claude is
    # selected) is the Claude rendering. Claude reads CLAUDE.md preferentially.
    $want = Get-RenderedRules $Harness
    if (Test-Path -LiteralPath $dst) {
        $have = Get-Content -LiteralPath $dst -Raw -Encoding UTF8
        if ($have -ceq $want) {
            [System.IO.File]::WriteAllText($dst, $want)
            Write-Host "  refreshed $dst"
        }
        else {
            Write-Warning "skipped $dst - exists and differs from the rendered rules (merge the template version into it if you want it)"
        }
        return
    }
    [System.IO.File]::WriteAllText($dst, $want)
    Write-Host "  installed $dst"
}

function Remove-ProjectAgents {
    param([string]$Target, [string]$FileName = 'AGENTS.md', [string]$Harness = 'opencode')
    $dst = Join-Path $Target $FileName
    if (-not (Test-Path -LiteralPath $dst)) { return }
    if (-not (Test-Path -LiteralPath $TemplateAgents)) { return }
    $have = Get-Content -LiteralPath $dst -Raw -Encoding UTF8
    $want = Get-RenderedRules $Harness
    if ($have -ceq $want) {
        Remove-Item -LiteralPath $dst -Force
        Write-Host "  removed  $dst"
    }
    else {
        Write-Warning "kept $dst - differs from the rendered rules"
    }
}

# Runs here (not next to the skills loop above): PowerShell executes top-down,
# so the Install/Remove-ProjectAgents calls must come after their definitions.
# Same placement as setup.sh (define-before-use).
if ($Scope -eq 'local') {
    if ($Clean) {
        Remove-ProjectAgents -Target $LocalTarget
        if (-not $skipClaudeRules) { Remove-ProjectAgents -Target $LocalTarget -FileName 'CLAUDE.md' -Harness 'claude' }
    }
    else {
        Install-ProjectAgents -Target $LocalTarget
        if (-not $skipClaudeRules) { Install-ProjectAgents -Target $LocalTarget -FileName 'CLAUDE.md' -Harness 'claude' }
    }
}

$installOpenCodeRules = (-not $skipOpenCodeRules) -and ($Scope -eq 'global')
$installCopilotRules = (-not $skipCopilotRules) -and ($Scope -eq 'global')
$installClaudeRules = (-not $skipClaudeRules) -and ($Scope -eq 'global')
$localScopeNote = "Local scope: user-level rules files not touched (project AGENTS.md/CLAUDE.md installed at the target instead)."

if ($Clean) {
    if ($installOpenCodeRules -or $installCopilotRules -or $installClaudeRules) {
        Write-Host "Cleaning always-on rules files"
    }
    elseif ($Scope -ne 'global') {
        Write-Host "  $localScopeNote"
    }
    if ($installOpenCodeRules) {
        $target = Join-Path $HOME '.config/opencode/AGENTS.md'
        Remove-RulesTarget $target 'opencode'
    }
    if ($installCopilotRules) {
        $target = Join-Path $HOME '.copilot/copilot-instructions.md'
        Remove-RulesTarget $target 'copilot'
    }
    if ($installClaudeRules) {
        $target = Join-Path $HOME '.claude\CLAUDE.md'
        Remove-RulesTarget $target 'claude'
    }
}
else {
    if ($installOpenCodeRules -or $installCopilotRules -or $installClaudeRules) {
        Write-Host "Installing always-on rules files"
    }
    elseif ($Scope -ne 'global') {
        Write-Host "  $localScopeNote"
    }
    # Render all chosen harnesses before writing any rules file, so a
    # missing fragment cannot leave the set half-installed.
    if ($installOpenCodeRules) { $null = Get-RenderedRules 'opencode' }
    if ($installCopilotRules) { $null = Get-RenderedRules 'copilot' }
    if ($installClaudeRules) { $null = Get-RenderedRules 'claude' }
    if ($installOpenCodeRules) {
        $target = Join-Path $HOME '.config/opencode/AGENTS.md'
        Install-RulesTarget $target 'opencode'
    }
    if ($installCopilotRules) {
        $target = Join-Path $HOME '.copilot/copilot-instructions.md'
        Install-RulesTarget $target 'copilot'
    }
    if ($installClaudeRules) {
        $target = Join-Path $HOME '.claude\CLAUDE.md'
        Install-RulesTarget $target 'claude'
    }
}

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
# as an HTML comment line right after the frontmatter, so refresh and -Clean
# can prove ownership: an existing file without the marker is never
# overwritten or deleted. Link mode installs OpenCode copies as file symlinks
# instead (the link itself is proof of ownership); Copilot copies are always
# written files because conversion changes the bytes, so a link to the source
# could not carry the converted frontmatter. On Windows, file symlinks may
# need Developer Mode/admin rights; when linking fails the script falls back
# to a copy with a warning.

function Get-AgentDescription {
    param([string]$Path)
    $m = Select-String -LiteralPath $Path -Pattern '^description:\s*(.+)' -Encoding UTF8 | Select-Object -First 1
    if ($m) { return $m.Matches[0].Groups[1].Value.Trim() }
    return ''
}

function Get-AgentBodyLines {
    param([string[]]$Lines)
    # Only the leading frontmatter counts: a body line of exactly --- (e.g. a
    # Markdown rule) must be kept. Files without leading frontmatter pass
    # through unchanged.
    $marks = @()
    for ($i = 0; $i -lt $Lines.Count -and $marks.Count -lt 2; $i++) {
        if ($Lines[$i] -eq '---') { $marks += $i }
    }
    if ($marks.Count -eq 2 -and $marks[0] -eq 0) {
        if ($marks[1] + 1 -ge $Lines.Count) { return @() }
        return $Lines[($marks[1] + 1)..($Lines.Count - 1)]
    }
    return $Lines
}

function Get-AgentTools {
    param([string]$Id)
    if ($Id -eq 'architect') { return "['read', 'search', 'edit']" }
    return "['read', 'search']"
}

function Get-ClaudeAgentTools {
    param([string]$Id)
    if ($Id -eq 'architect') { return 'Read, Grep, Glob, Edit, Write' }
    return 'Read, Grep, Glob, Bash'
}

function Test-AgentDstReady {
    param([string]$Dst)
    # Get-Item -Force (not Test-Path) so a dangling symlink is seen and
    # replaced instead of written through to a resurrected target path.
    $item = Get-Item -LiteralPath $Dst -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $true }
    if (Test-IsLink $Dst) {
        Remove-Item -LiteralPath $Dst -Force
        Write-Host "  unlinked $Dst"
        return $true
    }
    $existing = Get-Content -LiteralPath $Dst -Raw
    if ($existing -notlike "*$Marker*") {
        Write-Warning "skipped $Dst - exists and was not created by this script (back it up and remove it first to replace it)"
        return $false
    }
    return $true
}

function Remove-ManagedAgentFile {
    param([string]$Path)
    # Marker-aware removal for installed agent copies. Unlike
    # Remove-ManagedEntry (built for skill directories), a plain file without
    # the marker or link proof is never deleted.
    if (-not (Test-Path -LiteralPath $Path)) {
        $link = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        if (-not $link) { return }
    }
    if (Test-IsLink $Path) {
        # A file symlink: Remove-Item deletes the link itself, never the target.
        Remove-Item -LiteralPath $Path -Force
        Write-Host "  unlinked $Path"
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer) {
        Write-Warning "skipped $Path - exists but is not a managed agent file"
        return
    }
    $existing = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ($existing -notlike "*$Marker*") {
        Write-Warning "kept $Path - not created by this script"
        return
    }
    Remove-Item -LiteralPath $Path -Force
    Write-Host "  removed  $Path"
}

function Test-ManagedAgent {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $false }
    if (Test-IsLink $Path) { return $true }
    if ($item.PSIsContainer) { return $false }
    return ((Get-Content -LiteralPath $Path -Raw) -like "*$Marker*")
}

function Install-OpenCodeAgentCopy {
    param([string]$Src, [string]$Dst)
    $parent = Split-Path -Parent $Dst
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    if (Test-Path -LiteralPath $Dst -PathType Container) {
        Write-Warning "skipped $Dst - exists but is not a managed agent file"
        return $false
    }
    if (-not (Test-AgentDstReady $Dst)) { return $false }
    $lines = @(Get-Content -LiteralPath $Src -Encoding UTF8)
    $hasFm = ($lines.Count -gt 0 -and $lines[0] -eq '---')
    $out = New-Object System.Collections.Generic.List[string]
    if (-not $hasFm) {
        [void]$out.Add($Marker)
        [void]$out.Add('')
    }
    $dashes = 0
    foreach ($l in $lines) {
        [void]$out.Add($l)
        if ($hasFm -and $dashes -lt 2 -and $l -eq '---') {
            $dashes++
            if ($dashes -eq 2) { [void]$out.Add($Marker) }
        }
    }
    [System.IO.File]::WriteAllText($Dst, (($out -join "`n") + "`n"))
    Write-Host "  installed $Dst"
    return $true
}

function Install-CopilotAgentCopy {
    param([string]$Src, [string]$Dst, [string]$Id)
    $parent = Split-Path -Parent $Dst
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    if (Test-Path -LiteralPath $Dst -PathType Container) {
        Write-Warning "skipped $Dst - exists but is not a managed agent file"
        return $false
    }
    if (-not (Test-AgentDstReady $Dst)) { return $false }
    $desc = Get-AgentDescription $Src
    if ([string]::IsNullOrWhiteSpace($desc)) {
        throw "agent has no description frontmatter: $Src"
    }
    $tools = Get-AgentTools $Id
    $body = @(Get-AgentBodyLines @(Get-Content -LiteralPath $Src -Encoding UTF8))
    $out = New-Object System.Collections.Generic.List[string]
    [void]$out.Add('---')
    [void]$out.Add("description: $desc")
    [void]$out.Add("tools: $tools")
    [void]$out.Add('---')
    [void]$out.Add($Marker)
    foreach ($l in $body) { [void]$out.Add($l) }
    [System.IO.File]::WriteAllText($Dst, (($out -join "`n") + "`n"))
    Write-Host "  installed $Dst"
    return $true
}

function Install-ClaudeAgentCopy {
    param([string]$Src, [string]$Dst, [string]$Id)
    $parent = Split-Path -Parent $Dst
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    if (Test-Path -LiteralPath $Dst -PathType Container) {
        Write-Warning "skipped $Dst - exists but is not a managed agent file"
        return $false
    }
    if (-not (Test-AgentDstReady $Dst)) { return $false }
    $desc = Get-AgentDescription $Src
    if ([string]::IsNullOrWhiteSpace($desc)) {
        throw "agent has no description frontmatter: $Src"
    }
    $tools = Get-ClaudeAgentTools $Id
    $body = @(Get-AgentBodyLines @(Get-Content -LiteralPath $Src -Encoding UTF8))
    $out = New-Object System.Collections.Generic.List[string]
    [void]$out.Add('---')
    [void]$out.Add("name: $Id")
    [void]$out.Add("description: $desc")
    [void]$out.Add("tools: $tools")
    if ($Id -ne 'architect') { [void]$out.Add('disallowedTools: Edit, Write') }
    [void]$out.Add('---')
    [void]$out.Add($Marker)
    foreach ($l in $body) { [void]$out.Add($l) }
    [System.IO.File]::WriteAllText($Dst, (($out -join "`n") + "`n"))
    Write-Host "  installed $Dst"
    return $true
}

$AgentsDir = Join-Path $RepoRoot 'agents'
$installOpenCodeAgents = -not $skipOpenCodeRules
$installCopilotAgents = -not $skipCopilotRules
$installClaudeAgents = -not $skipClaudeRules
if ($Scope -eq 'global') {
    $openCodeAgentsDir = Join-Path $HOME '.config/opencode/agents'
    $copilotAgentsDir = Join-Path $HOME '.copilot/agents'
    $claudeAgentsDir = Join-Path $HOME '.claude\agents'
}
else {
    $openCodeAgentsDir = Join-Path $LocalTarget '.opencode/agents'
    $copilotAgentsDir = Join-Path $LocalTarget '.github/agents'
    $claudeAgentsDir = Join-Path $LocalTarget '.claude\agents'
}

$agentCount = 0
if ($installOpenCodeAgents -or $installCopilotAgents -or $installClaudeAgents) {
    if (-not (Test-Path -LiteralPath $AgentsDir -PathType Container)) {
        throw "agents directory not found: $AgentsDir (run the script from inside the repo)"
    }
    if ($Clean) { Write-Host "Cleaning managed agents" }
    else { Write-Host "Installing agents" }
    $agentFiles = @(Get-ChildItem -LiteralPath $AgentsDir -Filter '*.md' -File)
    if ((-not $Clean) -and ($agentFiles.Count -eq 0)) {
        throw "no agents found in $AgentsDir"
    }
    foreach ($f in $agentFiles) {
        $id = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
        if ($installOpenCodeAgents) {
            $dst = Join-Path $openCodeAgentsDir "$id.md"
            if ($Clean) {
                Remove-ManagedAgentFile $dst
            }
            elseif ((Test-Path -LiteralPath $dst) -and (Test-IsLink $dst)) {
                if ($Mode -eq 'link') {
                    Write-Host "  linked   $dst (already current)"
                    $agentCount++
                }
                else {
                    Remove-ManagedAgentFile $dst
                    if (Install-OpenCodeAgentCopy $f.FullName $dst) { $agentCount++ }
                }
            }
            elseif ($Mode -eq 'link') {
                Remove-ManagedAgentFile $dst
                if ((Test-Path -LiteralPath $dst) -or (Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue)) {
                    Write-Warning "skipped $dst - exists and was not created by this script"
                }
                else {
                    $parent = Split-Path -Parent $dst
                    if (-not (Test-Path -LiteralPath $parent)) {
                        New-Item -ItemType Directory -Path $parent -Force | Out-Null
                    }
                    $linked = $false
                    try {
                        New-Item -ItemType SymbolicLink -Path $dst -Target $f.FullName -ErrorAction Stop | Out-Null
                        Write-Host "  linked   $dst -> $($f.FullName)"
                        $linked = $true
                    }
                    catch {
                        Write-Warning "symlink failed for $dst ($($_.Exception.Message)); falling back to copy"
                        $linked = Install-OpenCodeAgentCopy $f.FullName $dst
                    }
                    if ($linked) { $agentCount++ }
                }
            }
            else {
                if (Install-OpenCodeAgentCopy $f.FullName $dst) { $agentCount++ }
            }
        }
        if ($installCopilotAgents) {
            $dst = Join-Path $copilotAgentsDir "$id.agent.md"
            if ($Clean) {
                Remove-ManagedAgentFile $dst
            }
            else {
                if (Install-CopilotAgentCopy $f.FullName $dst $id) { $agentCount++ }
            }
        }
        if ($installClaudeAgents) {
            $dst = Join-Path $claudeAgentsDir "$id.md"
            if ($Clean) {
                Remove-ManagedAgentFile $dst
            }
            else {
                if (Install-ClaudeAgentCopy $f.FullName $dst $id) { $agentCount++ }
            }
        }
    }
    if ($Clean) {
        $cleanDirs = @()
        if ($installOpenCodeAgents) { $cleanDirs += $openCodeAgentsDir }
        if ($installCopilotAgents) { $cleanDirs += $copilotAgentsDir }
        if ($installClaudeAgents) { $cleanDirs += $claudeAgentsDir }
        foreach ($d in $cleanDirs) {
            if ((Test-Path -LiteralPath $d -PathType Container) -and @(Get-ChildItem -LiteralPath $d -Force).Count -eq 0) {
                Remove-Item -LiteralPath $d -Force
                Write-Host "Removed empty $d"
            }
        }
        Write-Host "Done: cleaned managed agents"
    }
    else {
        Write-Host "Done: $agentCount agent files installed ($Mode)."
    }
}
