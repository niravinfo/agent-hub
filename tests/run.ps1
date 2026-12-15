#!/usr/bin/env pwsh
#
# Zero-dependency tests for lib/tui.ps1.
#
#   pwsh -NoProfile -File tests/run.ps1
#
# A failed assertion is recorded and the run continues, so one test reports
# every problem it found before the suite moves on.  Key handling needs a real
# terminal, so those cases drive a script under script(1); they skip cleanly
# where script(1) is absent or lacks util-linux's -qec flags.  Nothing here
# writes inside the repo: drivers and captures live in a temp directory.

$ErrorActionPreference = 'Stop'

# Native stderr carries the pty tools' own diagnostics; it is data here, not an
# error.
if (Get-Variable -Name 'PSNativeCommandUseErrorActionPreference' -ErrorAction SilentlyContinue) {
    $PSNativeCommandUseErrorActionPreference = $false
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$LibPath = Join-Path $RepoRoot 'lib/tui.ps1'
$TmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('agent-hub-tui-tests-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $TmpRoot -Force | Out-Null

# A blocked reader must fail the suite rather than stall it; script(1) has no
# timeout of its own, so cap the pty run from the outside.
$PtyTimeout = if ($env:PTY_TIMEOUT) { [int]$env:PTY_TIMEOUT } else { 20 }
# The keystrokes are held back: a fresh pty starts in canonical mode, and its
# line discipline eats DEL and Ctrl-U before the driver's first read switches
# it to raw.  A driver reaches that read in about 0.6s here; 1s was seen to
# lose keys on a loaded machine, so the default keeps a margin.
$PtySettle = if ($env:PTY_SETTLE) { [int]$env:PTY_SETTLE } else { 2 }
# Child-process tests re-enter this host's own interpreter, which is not always
# named pwsh: 5.1 ships as powershell.exe.
$HostExe = if ($PSVersionTable.PSEdition -eq 'Desktop') { 'powershell' } else { 'pwsh' }

$script:Skipped = 0
$script:TestFailed = $false
$script:TestSkipped = $false
$script:DriverCount = 0
$script:PtyOutput = ''
$script:PtyExit = 0

# Guarded so a missing library reports one failure per test instead of taking
# the whole suite down before it can say what is wrong.
if (Test-Path -LiteralPath $LibPath) { . $LibPath }

function Write-Fail {
    param([string]$Message)
    $script:TestFailed = $true
    Write-Host "    $Message"
}

# A test that cannot run here records a skip instead of a pass, so a missing
# pty tool never looks like a verified assertion.
function Write-Skip {
    param([string]$Note)
    $script:TestSkipped = $true
    if ($Note) { Write-Host "    $Note" }
}

function Assert-Equal {
    param([string]$Label, [object]$Want, [object]$Got)
    if ($Want -ceq $Got) { return }
    Write-Fail "${Label}: want [$Want] got [$Got]"
}

function Assert-Contains {
    param([string]$Label, [string]$Haystack, [string]$Needle)
    if ($null -ne $Haystack -and $Haystack.Contains($Needle)) { return }
    Write-Fail "${Label}: [$Needle] not in output: $(Get-Snippet $Haystack)"
}

# An escape sequence is never legitimate here.  This can only be asserted over
# redirected output: a console-attached pwsh wraps every line it writes in SGR
# resets of its own, whatever the library does.
function Assert-NoAnsi {
    param([string]$Label, [string]$Text)
    if ($null -eq $Text) { return }
    if ($Text.Contains([string][char]27 + '[')) { Write-Fail "${Label}: ANSI escape sequence in output" }
}

# One readable line for a failure message: controls and escapes removed.
function Get-Snippet {
    param([string]$Text)
    if (-not $Text) { return '' }
    $clean = ($Text -replace '[^\x20-\x7E\n]', '.') -replace '\n', '|'
    if ($clean.Length -gt 200) { $clean = $clean.Substring(0, 200) }
    return $clean
}

# Write a driver under the temp dir and return its path.  Every driver needs the
# library and a TERM that exercises the ANSI redraw path, so those are
# prepended; -Body is the test's own script.
function New-Driver {
    param([string]$Body)
    $script:DriverCount = $script:DriverCount + 1
    $path = Join-Path $TmpRoot ('driver-{0}.ps1' -f $script:DriverCount)
    $lib = $LibPath.Replace("'", "''")
    $lines = @(
        '$env:TERM = ''xterm-256color'''
        ". '$lib'"
        $Body
    )
    Set-Content -LiteralPath $path -Value $lines -Encoding ASCII
    return $path
}

# Feed keystrokes to a driver through a pty and return the run as a hash.
# Skip is $true -- with a Note -- where the pty tools are unusable.  -Keys is a
# printf format: escapes are interpreted, so it may not contain a quote.
function Invoke-Pty {
    param(
        [Parameter(Mandatory = $true)][string]$Driver,
        [string]$Keys = '',
        [int]$Timeout = 0
    )
    $result = @{ Output = ''; ExitCode = 0; Skip = $false; Note = '' }

    if (-not (Get-Command -Name 'script' -ErrorAction SilentlyContinue)) {
        $result.Skip = $true
        $result.Note = 'SKIP: pty tests (script(1) not found)'
        return $result
    }
    if (-not (Get-Command -Name 'bash' -ErrorAction SilentlyContinue)) {
        $result.Skip = $true
        $result.Note = 'SKIP: pty tests (bash not found)'
        return $result
    }
    # Some implementations (macOS, BSD) reject util-linux's -qec.
    $probe = & bash -c "printf '' | script -qec 'printf PTYOK' /dev/null 2>&1" | Out-String
    if ($LASTEXITCODE -ne 0 -or $probe -notmatch 'PTYOK') {
        $result.Skip = $true
        $result.Note = 'SKIP: pty tests (script(1) has no -qec)'
        return $result
    }

    $cap = ''
    if ($Timeout -gt 0 -and (Get-Command -Name 'timeout' -ErrorAction SilentlyContinue)) {
        $cap = "timeout $Timeout "
    }
    # The feeder's stderr is dropped: a driver that has already exited closes
    # the pty, which makes printf complain about a broken pipe.  That is a
    # symptom of the run, never the failure the test is reporting.
    $feed = ''
    if ($Keys) { $feed = "{ sleep $PtySettle; printf '%b' '$Keys'; } 2>/dev/null | " }

    # TERM has to name a terminal the .NET console reader can resolve, whatever
    # the caller's environment says.
    $savedTerm = $env:TERM
    $env:TERM = 'xterm-256color'
    try {
        $result.Output = & bash -c "${feed}${cap}script -qec 'pwsh -NoProfile -File `"$Driver`"' /dev/null 2>&1" | Out-String
    }
    finally {
        $env:TERM = $savedTerm
    }
    $result.ExitCode = $LASTEXITCODE
    return $result
}

# Run a driver and stash its output in $PtyOutput / $PtyExit; $false means the
# test skipped.  A run killed by the pty cap fails here, so no test can mistake
# a stall for a passing assertion.
function Start-PtyTest {
    param([string]$Driver, [string]$Keys = '')
    $r = Invoke-Pty -Driver $Driver -Keys $Keys -Timeout $PtyTimeout
    if ($r.Skip) {
        Write-Skip $r.Note
        return $false
    }
    $script:PtyOutput = $r.Output
    $script:PtyExit = $r.ExitCode
    if ($r.ExitCode -eq 124) { Write-Fail "pty run exceeded ${PtyTimeout}s" }
    return $true
}

# pwsh's own host wraps every Write-Host / Write-Output line in SGR resets
# whenever a console is attached, and the .NET reader emits keypad-mode
# sequences; both are noise in a captured typescript.
function Remove-Ansi {
    param([string]$Text)
    if (-not $Text) { return '' }
    return ($Text -replace '\x1b(\[[0-9;?]*[A-Za-z]|[=>])', '')
}

# The last `RESULT=...` line a driver printed, with the pty's CR and the host's
# escapes stripped.  This is what lets a test assert an exact value rather than
# a substring.
function Get-PtyResult {
    param([string]$Output)
    if (-not $Output) { return '' }
    $lines = @((Remove-Ansi $Output) -replace "`r", '' -split "`n" |
        Where-Object { $_.Contains('RESULT=') })
    if ($lines.Count -eq 0) { return '' }
    return $lines[$lines.Count - 1].Trim()
}

function Test-GlyphAsciiFallback {
    # TERM=dumb is the documented ASCII trigger.
    $savedTerm = $env:TERM
    $env:TERM = 'dumb'
    try { Initialize-Tui; Restore-Tui }
    finally { $env:TERM = $savedTerm }

    Assert-Equal -Label 'TERM=dumb leaves ANSI off' -Want 0 -Got $TuiAnsi
    Assert-Equal -Label 'TERM=dumb leaves glyphs ASCII' -Want 0 -Got $TuiUnicode
    Assert-Equal -Label 'a pointer glyph is set' -Want $true -Got ($TuiPointer.Length -gt 0)

    $bad = 0
    foreach ($ch in $TuiPointer.ToCharArray()) {
        if ([int]$ch -gt 0x7F) { $bad = $bad + 1 }
    }
    Assert-Equal -Label 'pointer has no code point above 0x7F' -Want 0 -Got $bad
}

# The glyphs are built from code points precisely so a legacy 5.1 console never
# sees mojibake from a UTF-8 literal or a BOM.
function Test-GlyphsAreAsciiSource {
    if (-not (Test-Path -LiteralPath $LibPath)) {
        Write-Fail "lib/tui.ps1 is missing ($LibPath)"
        return
    }
    $bytes = [System.IO.File]::ReadAllBytes($LibPath)
    $bad = 0
    foreach ($b in $bytes) {
        if ($b -gt 0x7F) { $bad = $bad + 1 }
    }
    Assert-Equal -Label 'no byte above 0x7F in lib/tui.ps1' -Want 0 -Got $bad
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        Write-Fail 'lib/tui.ps1 starts with a UTF-8 BOM'
    }
}

function Test-MenuDownEnterSelectsSecond {
    $body = @'
$i = Show-TuiMenu -Title 'Pick' -Options @('Alpha', 'Beta') -Default 0
Write-Output "RESULT=$i"
'@
    if (-not (Start-PtyTest -Driver (New-Driver -Body $body) -Keys '\x1b[B\n')) { return }
    Assert-Equal -Label 'the menu aborts cleanly' -Want 0 -Got $PtyExit
    Assert-Contains -Label 'down then enter selects index 1' -Haystack $PtyOutput -Needle 'RESULT=1'
}

function Test-MultiRequiresOne {
    $body = @'
$v = Show-TuiMulti -Title 'Pick' -Options @('A', 'B') -Default @($false, $false)
$bits = ''
foreach ($on in $v) { if ($on) { $bits = $bits + '1' } else { $bits = $bits + '0' } }
Write-Output "RESULT=$bits"
'@
    if (-not (Start-PtyTest -Driver (New-Driver -Body $body) -Keys '\n')) { return }
    # Enter is refused while every box is off; the closed pty then aborts the
    # widget, so no result line may appear and the run may not stall.
    if ($PtyOutput -match 'RESULT=') { Write-Fail "empty selection advanced: $(Get-Snippet $PtyOutput)" }
    Assert-Equal -Label 'the closed pty aborted instead of hanging' -Want 130 -Got $PtyExit
}

function Test-InputBackspace {
    $body = @'
$s = Read-TuiInput -Title 'Path' -Default '/base'
Write-Output "RESULT=$s"
'@
    if (-not (Start-PtyTest -Driver (New-Driver -Body $body) -Keys 'x\x7f\x7f\n')) { return }
    # '/base' + x is '/basex'; two backspaces leave '/bas', pinned exactly so a
    # lost delete fails.
    Assert-Equal -Label 'typed char then two deletes' -Want 'RESULT=/bas' -Got (Get-PtyResult $PtyOutput)
}

# A run whose output is not a console must stay escape-free, whatever TERM says.
function Test-NoAnsiWhenRedirected {
    $body = @'
Initialize-Tui
Write-TuiBanner -Title 'Setup'
Write-Output "RESULT=ANSI=$TuiAnsi"
Restore-Tui
'@
    $out = & $HostExe -NoProfile -File (New-Driver -Body $body) 2>&1 | Out-String
    Assert-Equal -Label 'a redirected run leaves ANSI off' -Want 'RESULT=ANSI=0' -Got (Get-PtyResult $out)
    Assert-NoAnsi -Label 'a redirected banner' -Text $out
}

# The complement of the fallback test: on a console that can render the glyphs,
# the pointer must actually be one of them.
function Test-GlyphUnicodeUnderPty {
    $body = @'
Initialize-Tui
$point = ''
foreach ($ch in $TuiPointer.ToCharArray()) { $point = $point + ('{0:X4} ' -f [int]$ch) }
Write-Output "RESULT=ANSI=$TuiAnsi UNI=$TuiUnicode P=$point"
Restore-Tui
'@
    if (-not (Start-PtyTest -Driver (New-Driver -Body $body))) { return }
    # A driver that could not load the library reports no usable capability
    # values, which is a failure here rather than a reason to skip.
    if ($PtyOutput -notmatch 'RESULT=ANSI=[01] ') {
        Write-Fail "the driver produced no capability result: $(Get-Snippet $PtyOutput)"
        return
    }
    if ($PtyOutput -notmatch 'ANSI=1') {
        Write-Skip 'SKIP: glyph test (console has no VT support)'
        return
    }
    if ($PtyOutput -notmatch 'UNI=1') {
        Write-Skip 'SKIP: glyph test (console encoding cannot render the glyphs)'
        return
    }
    Assert-Contains -Label 'the unicode pointer is the arrow glyph' -Haystack $PtyOutput -Needle 'P=276F '
}

# OpenCode v2 requires server names under mcp.servers. The template is what
# setup-mcp writes, so a v1-shaped template silently produces an ignored config.
function Test-OpencodeTemplateUsesV2Shape {
    $path = Join-Path $RepoRoot 'mcp/opencode.jsonc'
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Fail 'mcp/opencode.jsonc is missing'
        return
    }
    $text = (Get-Content -LiteralPath $path -Raw) -replace '(?m)^\s*//.*$', ''
    try { $doc = $text | ConvertFrom-Json }
    catch {
        Write-Fail "mcp/opencode.jsonc is not valid JSON after comments are removed: $($_.Exception.Message)"
        return
    }
    Assert-Equal -Label 'context7 is nested under mcp.servers' `
        -Want 'https://mcp.context7.com/mcp' `
        -Got $doc.mcp.servers.context7.url
}

# Copilot CLI reads .mcp.json for workspace config; .vscode/mcp.json is for
# VS Code and is not read by the CLI. The project-level target must use the
# former so the wizard's Copilot choice does what it says.
function Test-CopilotProjectTargetIsMcpJson {
    $path = Join-Path $RepoRoot 'setup-mcp.ps1'
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Fail 'setup-mcp.ps1 is missing'
        return
    }
    $text = Get-Content -LiteralPath $path -Raw
    Assert-Contains -Label 'project-level Copilot writes .mcp.json' -Haystack $text -Needle '.mcp.json'
    if ($text.Contains('.vscode/mcp.json')) {
        Write-Fail 'setup-mcp.ps1 still targets .vscode/mcp.json for Copilot'
    }
}

# The wizard and the template must agree. Run the non-interactive path against
# a throwaway USERPROFILE and check the file OpenCode actually reads. This is
# Windows-only because PowerShell on Linux resolves $HOME from the passwd file,
# not from USERPROFILE.
function Test-McpInstallerWritesOpencodeV2 {
    if ($env:OS -ne 'Windows_NT') {
        Write-Skip 'SKIP: Windows-only installer test'
        return
    }
    $root = Join-Path $TmpRoot ('mcp-' + [Guid]::NewGuid().ToString('N'))
    $homeDir = Join-Path $root 'home'
    $project = Join-Path $root 'project'
    New-Item -ItemType Directory -Path $homeDir, $project -Force | Out-Null
    $savedProfile = $env:USERPROFILE
    try {
        $env:USERPROFILE = $homeDir
        Push-Location $project
        try {
            $out = & $HostExe -NoProfile -File (Join-Path $RepoRoot 'setup-mcp.ps1') -Defaults 2>&1 | Out-String
        }
        finally {
            Pop-Location
        }
        $file = Join-Path $homeDir '.config/opencode/opencode.json'
        if (-not (Test-Path -LiteralPath $file)) {
            Write-Fail "setup-mcp.ps1 did not write the OpenCode user config: $(Get-Snippet $out)"
            return
        }
        $doc = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
        Assert-Equal -Label 'installed OpenCode config is v2-shaped' `
            -Want 'https://mcp.context7.com/mcp' `
            -Got $doc.mcp.servers.context7.url
        Assert-Contains -Label 'install output reports context7' -Haystack $out -Needle 'context7'
    }
    finally {
        $env:USERPROFILE = $savedProfile
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# The rules template has per-harness fragments: the OpenCode destination must
# get the OpenCode sections, the Copilot destination the Copilot sections,
# never a verbatim copy of one template to both. Run the non-interactive
# installer against throwaway USERPROFILEs and inspect the written files.
function Test-RulesRenderPerHarness {
    if ($env:OS -ne 'Windows_NT') {
        Write-Skip 'SKIP: Windows-only installer test'
        return
    }
    $marker = '<!-- agent-hub:managed -->'
    $root = Join-Path $TmpRoot ('rules-' + [Guid]::NewGuid().ToString('N'))
    $homeDir = Join-Path $root 'home'
    $home2 = Join-Path $root 'home2'
    $home3 = Join-Path $root 'home3'
    New-Item -ItemType Directory -Path $homeDir, $home2, $home3 -Force | Out-Null
    $savedProfile = $env:USERPROFILE
    $setup = Join-Path $RepoRoot 'setup.ps1'
    $frag = Join-Path $RepoRoot 'setup/fragments/opencode/tool-mapping.md'
    $fragBak = "$frag.bak-test"
    try {
        # Main path: both harnesses rendered, refresh, then clean.
        $env:USERPROFILE = $homeDir
        $out = & $HostExe -NoProfile -File $setup -Yes 2>&1 | Out-String
        $ocFile = Join-Path $homeDir '.config/opencode/AGENTS.md'
        $cpFile = Join-Path $homeDir '.copilot/copilot-instructions.md'
        if (-not (Test-Path -LiteralPath $ocFile)) { Write-Fail "opencode rules file not written: $(Get-Snippet $out)" }
        if (-not (Test-Path -LiteralPath $cpFile)) { Write-Fail "copilot rules file not written: $(Get-Snippet $out)" }
        if ((Test-Path -LiteralPath $ocFile) -and (Test-Path -LiteralPath $cpFile)) {
            $oc = Get-Content -LiteralPath $ocFile -Raw
            $cp = Get-Content -LiteralPath $cpFile -Raw
            Assert-Contains -Label 'opencode rules keep patch mapping' -Haystack $oc -Needle 'patchText'
            Assert-Contains -Label 'opencode rules keep sessionID continuation' -Haystack $oc -Needle 'sessionID'
            Assert-Contains -Label 'copilot rules use copilot mapping' -Haystack $cp -Needle '## Tool mapping (Copilot)'
            Assert-Contains -Label 'copilot rules note non-aliases' -Haystack $cp -Needle 'are not Copilot tool names'
            Assert-Contains -Label 'copilot rules use slash skills' -Haystack $cp -Needle '/<skill-id>'
            if ($cp.Contains('patchText')) { Write-Fail 'copilot rules contain patchText (opencode fragment leaked)' }
            if ($cp.Contains('`sessionID` to continue')) { Write-Fail 'copilot rules contain sessionID continuation (opencode fragment leaked)' }
            if ($oc.Contains('agent-hub:fragment:') -or $cp.Contains('agent-hub:fragment:')) { Write-Fail 'rendered rules still contain a fragment placeholder' }
            if ($oc.Contains("`r") -or $cp.Contains("`r")) { Write-Fail 'rendered rules contain CR bytes (want LF only)' }
            Assert-Contains -Label 'shared core in opencode rules' -Haystack $oc -Needle '## Red Flags'
            Assert-Contains -Label 'shared core in copilot rules' -Haystack $cp -Needle '## Red Flags'
                        if ($oc.Contains('## Skill catalog') -or $cp.Contains('## Skill catalog')) { Write-Fail 'rendered rules still contain the Skill catalog (slimmed out)' }
            if ($oc.Contains('## Agents') -or $cp.Contains('## Agents')) { Write-Fail 'rendered rules still contain the Agents table (slimmed out)' }
            if ($oc.Contains('## Loading skills') -or $cp.Contains('## Loading skills')) { Write-Fail 'rendered rules still contain a Loading skills section (removed; fallback lives in the mapping)' }
            Assert-Contains -Label 'fallback read path in opencode mapping' -Haystack $oc -Needle 'If the skill is not discoverable, read'
            Assert-Contains -Label 'fallback read path in copilot mapping' -Haystack $cp -Needle 'If the skill is not discoverable, read'

            $ocLast = (($oc.Trim() -split "`n")[-1]).Trim()
            if ($ocLast -cne $marker) { Write-Fail "opencode rules last line is not the managed marker: [$ocLast]" }
            $cpLast = (($cp.Trim() -split "`n")[-1]).Trim()
            if ($cpLast -cne $marker) { Write-Fail "copilot rules last line is not the managed marker: [$cpLast]" }
        }
        # Refresh is idempotent, then clean removes our rendered files.
        $out = & $HostExe -NoProfile -File $setup -Yes 2>&1 | Out-String
        if (Test-Path -LiteralPath $ocFile) {
            Assert-Contains -Label 'refreshed opencode rules still rendered' -Haystack (Get-Content -LiteralPath $ocFile -Raw) -Needle 'patchText'
        }
        $out = & $HostExe -NoProfile -File $setup -Yes -Clean 2>&1 | Out-String
        if (Test-Path -LiteralPath $ocFile) { Write-Fail 'clean did not remove rendered opencode rules' }
        if (Test-Path -LiteralPath $cpFile) { Write-Fail 'clean did not remove rendered copilot rules' }

        # Ownership: a user's own unmarked file is preserved by install and clean.
        $env:USERPROFILE = $home2
        $mineDir = Join-Path $home2 '.copilot'
        New-Item -ItemType Directory -Path $mineDir -Force | Out-Null
        $mine = Join-Path $mineDir 'copilot-instructions.md'
        Set-Content -LiteralPath $mine -Value 'my own rules' -Encoding utf8
        $out = & $HostExe -NoProfile -File $setup -Yes 2>&1 | Out-String
        Assert-Contains -Label 'unmarked copilot file preserved on install' -Haystack (Get-Content -LiteralPath $mine -Raw) -Needle 'my own rules'
        $out = & $HostExe -NoProfile -File $setup -Yes -Clean 2>&1 | Out-String
        if (-not (Test-Path -LiteralPath $mine)) { Write-Fail 'clean removed an unmarked user copilot file' }

        if ($oc.Contains('are not Copilot tool names')) { Write-Fail 'opencode rules contain copilot mapping line (copilot fragment leaked)' }
        if (-not $oc.Contains([string][char]0x2192)) { Write-Fail 'opencode rules lost the UTF-8 arrow character' }

        # Byte preservation: an unmarked user file (CRLF, no trailing newline)
        # is hash-identical after install and clean.
        $home2b = Join-Path $root 'home2b'
        $mine2Dir = Join-Path $home2b '.copilot'
        New-Item -ItemType Directory -Path $mine2Dir -Force | Out-Null
        $mine2 = Join-Path $mine2Dir 'copilot-instructions.md'
        [System.IO.File]::WriteAllText($mine2, "my own rules`r`nsecond line")
        $mineHash = (Get-FileHash -LiteralPath $mine2 -Algorithm SHA256).Hash
        $env:USERPROFILE = $home2b
        $out = & $HostExe -NoProfile -File $setup -Yes 2>&1 | Out-String
        if ((Get-FileHash -LiteralPath $mine2 -Algorithm SHA256).Hash -cne $mineHash) { Write-Fail 'install changed an unmarked user copilot file bytes' }
        $out = & $HostExe -NoProfile -File $setup -Yes -Clean 2>&1 | Out-String
        if ((Get-FileHash -LiteralPath $mine2 -Algorithm SHA256).Hash -cne $mineHash) { Write-Fail 'clean changed an unmarked user copilot file bytes' }

        # Documented Windows path is PowerShell 5.1: rendering there must not
        # mojibake the UTF-8 template (bare Get-Content decodes as ANSI).
        $ps51 = Get-Command 'powershell.exe' -ErrorAction SilentlyContinue
        if ($ps51) {
            $home51 = Join-Path $root 'home51'
            New-Item -ItemType Directory -Path $home51 -Force | Out-Null
            $env:USERPROFILE = $home51
            $out = & $ps51.Source -NoProfile -File $setup -Yes 2>&1 | Out-String
            $oc51 = Join-Path $home51 '.config/opencode/AGENTS.md'
            if (Test-Path -LiteralPath $oc51) {
                $oc51text = Get-Content -LiteralPath $oc51 -Raw -Encoding UTF8
                if (-not $oc51text.Contains([string][char]0x2192)) { Write-Fail 'powershell 5.1 rendering lost the UTF-8 arrow character' }
                if ($oc51text.Contains([string][char]0x00E2)) { Write-Fail 'powershell 5.1 rendering contains mojibake' }
            }
            else {
                Write-Fail "powershell 5.1 did not write opencode rules: $(Get-Snippet $out)"
            }
        }

        # CRLF fragment sources still render LF-only output.
        $fragCp = Join-Path $RepoRoot 'setup/fragments/copilot/tool-mapping.md'
        $home4 = Join-Path $root 'home4'
        New-Item -ItemType Directory -Path $home4 -Force | Out-Null
        $origCp = [System.IO.File]::ReadAllText($fragCp)
        try {
            $crlfCp = ($origCp -replace "`r`n", "`n") -replace "`n", "`r`n"
            [System.IO.File]::WriteAllText($fragCp, $crlfCp)
            $env:USERPROFILE = $home4
            $out = & $HostExe -NoProfile -File $setup -Yes 2>&1 | Out-String
            $cp4 = Join-Path $home4 '.copilot/copilot-instructions.md'
            if (Test-Path -LiteralPath $cp4) {
                $cp4text = Get-Content -LiteralPath $cp4 -Raw
                if ($cp4text.Contains("`r")) { Write-Fail 'CRLF fragment produced CR bytes in copilot rules' }
                Assert-Contains -Label 'CRLF fragment still renders copilot mapping' -Haystack $cp4text -Needle '## Tool mapping (Copilot)'
            }
            else {
                Write-Fail "CRLF fragment run did not write copilot rules: $(Get-Snippet $out)"
            }
        }
        finally {
            [System.IO.File]::WriteAllText($fragCp, $origCp)
        }

        # An empty fragment is an error, not a sectionless rules file.
        $fragOcSub = Join-Path $RepoRoot 'setup/fragments/opencode/subagents.md'
        $home5 = Join-Path $root 'home5'
        New-Item -ItemType Directory -Path $home5 -Force | Out-Null
        $origOcLoad = [System.IO.File]::ReadAllText($fragOcSub)
        try {
            [System.IO.File]::WriteAllText($fragOcSub, '')
            $env:USERPROFILE = $home5
            $out = & $HostExe -NoProfile -File $setup -Yes 2>&1 | Out-String
            if ($LASTEXITCODE -eq 0) { Write-Fail 'installer succeeded with an empty fragment (want fail-closed)' }
            if (Test-Path -LiteralPath (Join-Path $home5 '.config/opencode/AGENTS.md')) { Write-Fail 'installer wrote opencode rules despite empty fragment' }
        }
        finally {
            [System.IO.File]::WriteAllText($fragOcSub, $origOcLoad)
        }

        # Local scope renders the OpenCode variant into the project AGENTS.md
        # (run a copied minimal tree so the repo itself is not the target).
        $copyRoot = Join-Path $root 'copy'
        New-Item -ItemType Directory -Path (Join-Path $copyRoot 'skills/brainstorming') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $RepoRoot 'lib') -Destination (Join-Path $copyRoot 'lib') -Recurse -Force
        Copy-Item -LiteralPath (Join-Path $RepoRoot 'setup') -Destination (Join-Path $copyRoot 'setup') -Recurse -Force
        Copy-Item -LiteralPath (Join-Path $RepoRoot 'skills/brainstorming/SKILL.md') -Destination (Join-Path $copyRoot 'skills/brainstorming/SKILL.md') -Force
        Copy-Item -LiteralPath (Join-Path $RepoRoot 'agents') -Destination (Join-Path $copyRoot 'agents') -Recurse -Force
        Copy-Item -LiteralPath (Join-Path $RepoRoot 'setup.ps1') -Destination (Join-Path $copyRoot 'setup.ps1') -Force
        $copySetup = Join-Path $copyRoot 'setup.ps1'
        $projectAgents = Join-Path $copyRoot 'AGENTS.md'
        $env:USERPROFILE = $homeDir
        $out = & $HostExe -NoProfile -File $copySetup -Scope local -Yes 2>&1 | Out-String
        if (-not (Test-Path -LiteralPath $projectAgents)) {
            Write-Fail "local scope did not write project AGENTS.md: $(Get-Snippet $out)"
        }
        else {
            $pa = Get-Content -LiteralPath $projectAgents -Raw
            Assert-Contains -Label 'local project rules are the opencode rendering' -Haystack $pa -Needle 'patchText'
            if ($pa.Contains('agent-hub:fragment:')) { Write-Fail 'local project rules still contain a fragment placeholder' }
            $paLast = (($pa.Trim() -split "`n")[-1]).Trim()
            if ($paLast -cne $marker) { Write-Fail "local project rules last line is not the managed marker: [$paLast]" }
        }
        $out = & $HostExe -NoProfile -File $copySetup -Scope local -Yes -Clean 2>&1 | Out-String
        if (Test-Path -LiteralPath $projectAgents) { Write-Fail 'local clean did not remove rendered project AGENTS.md' }
        Set-Content -LiteralPath $projectAgents -Value 'my own project rules' -Encoding utf8
        $paHash = (Get-FileHash -LiteralPath $projectAgents -Algorithm SHA256).Hash
        $out = & $HostExe -NoProfile -File $copySetup -Scope local -Yes 2>&1 | Out-String
        if ((Get-FileHash -LiteralPath $projectAgents -Algorithm SHA256).Hash -cne $paHash) { Write-Fail 'local install changed an unmarked project AGENTS.md' }
        # No plugin namespace: agent-hub installs bare skill ids, so the
        # superpowers: prefix must not appear in sources or rendered rules.
        $skillHits = @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'skills') -Recurse -File -Include *.md | Select-String -SimpleMatch 'superpowers:')
        if ($skillHits.Count -gt 0) { Write-Fail "skill bodies still contain the superpowers: namespace prefix ($($skillHits.Count) hits)" }
        if ($oc.Contains('superpowers:') -or $cp.Contains('superpowers:')) { Write-Fail 'rendered rules still contain the superpowers: namespace prefix' }
        # Fail closed: a missing fragment errors and writes nothing.
        $env:USERPROFILE = $home3
        if (Test-Path -LiteralPath $frag) {
            Move-Item -LiteralPath $frag -Destination $fragBak
            try {
                $out = & $HostExe -NoProfile -File $setup -Yes 2>&1 | Out-String
                if ($LASTEXITCODE -eq 0) { Write-Fail 'installer succeeded with a missing fragment (want fail-closed)' }
                if (Test-Path -LiteralPath (Join-Path $home3 '.config/opencode/AGENTS.md')) { Write-Fail 'installer wrote opencode rules despite missing fragment' }
            }
            finally {
                Move-Item -LiteralPath $fragBak -Destination $frag -Force
            }
        }
        else {
            Write-Fail "opencode tool-mapping fragment missing: $frag"
        }
    }
    finally {
        $env:USERPROFILE = $savedProfile
        if (Test-Path -LiteralPath $fragBak) { Move-Item -LiteralPath $fragBak -Destination $frag -Force }
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}
function Invoke-Main {
    $names = @(Get-ChildItem -Path function: |
        Where-Object { $_.Name -like 'Test-*' } |
        ForEach-Object { $_.Name } |
        Sort-Object)
    if ($names.Count -eq 0) {
        Write-Host 'no tests discovered'
        return 1
    }

    $run = 0
    $failed = 0
    foreach ($name in $names) {
        $script:TestFailed = $false
        $script:TestSkipped = $false
        $run = $run + 1
        Write-Host -NoNewline ('{0} ... ' -f $name.Substring(5))
        try { $null = & $name }
        catch { Write-Fail "unhandled error: $(($_.Exception.Message -replace '\s+', ' ').Trim())" }
        if ($script:TestFailed) { Write-Host 'FAIL'; $failed = $failed + 1 }
        elseif ($script:TestSkipped) { Write-Host 'skip'; $script:Skipped = $script:Skipped + 1 }
        else { Write-Host 'ok' }
    }

    Write-Host ''
    Write-Host ('{0} run, {1} failed, {2} skipped' -f $run, $failed, $script:Skipped)
    if ($failed -gt 0) { return 1 }
    return 0
}

$exitCode = 1
try { $exitCode = Invoke-Main }
finally { Remove-Item -LiteralPath $TmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
exit $exitCode
