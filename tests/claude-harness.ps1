#!/usr/bin/env pwsh
# Project-level-only test for Claude harness support in setup.ps1.
# Copies the repo to a temp dir and runs the COPY with -Scope local, so
# no global/user-level file on this machine is ever touched.
#   pwsh -NoProfile -File tests/claude-harness.ps1
$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$script:Failures = 0
function Assert-True {
    param([string]$Label, [bool]$Cond)
    if ($Cond) { Write-Host "  PASS $Label" }
    else { Write-Host "  FAIL $Label"; $script:Failures++ }
}
function Assert-Contains {
    param([string]$Label, [string]$Haystack, [string]$Needle)
    Assert-True $Label ($null -ne $Haystack -and $Haystack.Contains($Needle))
}
function Assert-NotContains {
    param([string]$Label, [string]$Haystack, [string]$Needle)
    Assert-True $Label ($null -eq $Haystack -or -not $Haystack.Contains($Needle))
}
function Read-Text { param([string]$Path)
    if (Test-Path -LiteralPath $Path) { return Get-Content -LiteralPath $Path -Raw -Encoding UTF8 }
    return $null
}
$TmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('agent-hub-claude-test-' + [Guid]::NewGuid().ToString('N'))
$Copy = Join-Path $TmpRoot 'repo'
$HostExe = (Get-Process -Id $PID).Path
try {
    New-Item -ItemType Directory -Path $Copy -Force | Out-Null
    Get-ChildItem -LiteralPath $RepoRoot -Force | Where-Object { $_.Name -ne '.git' } |
        ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $Copy -Recurse -Force }
    $userSkillDir = Join-Path $Copy '.claude\skills\brainstorming'
    New-Item -ItemType Directory -Path $userSkillDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $userSkillDir 'SKILL.md') -Value 'USER OWNED SKILL' -Encoding UTF8
    $setup = Join-Path $Copy 'setup.ps1'
    $out = & $HostExe -NoProfile -ExecutionPolicy Bypass -File $setup -Scope local -Yes 2>&1 | Out-String
    Assert-True 'local install exits 0' ($LASTEXITCODE -eq 0)
    $claudeMd = Join-Path $Copy 'CLAUDE.md'
    $claudeText = Read-Text $claudeMd
    Assert-True 'project CLAUDE.md installed' ($null -ne $claudeText)
    Assert-Contains 'CLAUDE.md has upstream Claude notes' $claudeText '# Claude Code Tool Notes'
    Assert-Contains 'CLAUDE.md carries managed marker' $claudeText '<!-- agent-hub:managed -->'
    Assert-NotContains 'CLAUDE.md has no OpenCode todowrite' $claudeText 'todowrite'
    Assert-True 'existing local AGENTS.md still installed' (Test-Path -LiteralPath (Join-Path $Copy 'AGENTS.md'))
    Assert-True 'Claude skills installed' (Test-Path -LiteralPath (Join-Path $Copy '.claude\skills\writing-plans\SKILL.md'))
    $userText = Read-Text (Join-Path $userSkillDir 'SKILL.md')
    Assert-Contains 'user-owned Claude skill preserved' $userText 'USER OWNED SKILL'
    $reviewer = Read-Text (Join-Path $Copy '.claude\agents\code-reviewer.md')
    Assert-True 'Claude code-reviewer agent installed' ($null -ne $reviewer)
    Assert-Contains 'reviewer slug name' $reviewer 'name: code-reviewer'
    Assert-Contains 'reviewer tools include Bash' $reviewer 'Bash'
    Assert-Contains 'reviewer disallowedTools denies Edit' $reviewer 'disallowedTools: Edit, Write'
    Assert-NotContains 'reviewer drops OpenCode permissions' $reviewer 'action: edit'
    Assert-Contains 'reviewer body preserved' $reviewer 'senior code reviewer'
    $architect = Read-Text (Join-Path $Copy '.claude\agents\architect.md')
    Assert-True 'Claude architect agent installed' ($null -ne $architect)
    Assert-Contains 'architect tools include Edit' $architect 'Edit'
    Write-Host $out
    $out2 = & $HostExe -NoProfile -ExecutionPolicy Bypass -File $setup -Scope local -Yes -Clean 2>&1 | Out-String
    Assert-True 'local clean exits 0' ($LASTEXITCODE -eq 0)
    Assert-True 'clean removes CLAUDE.md' (-not (Test-Path -LiteralPath $claudeMd))
    Assert-True 'clean removes Claude agents' (-not (Test-Path -LiteralPath (Join-Path $Copy '.claude\agents\code-reviewer.md')))
    Assert-True 'clean removes installed Claude skills' (-not (Test-Path -LiteralPath (Join-Path $Copy '.claude\skills\writing-plans\SKILL.md')))
    $userText2 = Read-Text (Join-Path $userSkillDir 'SKILL.md')
    Assert-Contains 'clean keeps user-owned Claude skill' $userText2 'USER OWNED SKILL'
}
finally {
    Remove-Item -LiteralPath $TmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:Failures -gt 0) { Write-Host "FAILURES: $script:Failures"; exit 1 }
Write-Host 'ALL PASS'
