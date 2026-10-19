[CmdletBinding()]
param(
    [string]$ProjectRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [ValidateSet('Auto', 'Codex', 'Claude', 'All')]
    [string]$Agent = 'Auto'
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
$excluded = @('.git', 'target', 'node_modules', '.claude', '.agents', '.codex', '.idea', 'build', 'dist')
$roots = @(
    (Join-Path $root 'Base'),
    (Join-Path $root 'Plugin'),
    (Join-Path $root 'building-scm')
) | Where-Object { Test-Path -LiteralPath $_ }

function Find-Skills([string]$Start) {
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($Start)
    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        $skill = Join-Path $current 'SKILL.md'
        $pom = Join-Path $current 'pom.xml'
        if ((Test-Path -LiteralPath $skill) -and (Test-Path -LiteralPath $pom)) { Get-Item -LiteralPath $skill }
        Get-ChildItem -LiteralPath $current -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notin $excluded } |
            ForEach-Object { $stack.Push($_.FullName) }
    }
}
function Target([string]$Name) {
    if ($Name -eq 'Codex') { $dir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }; $cmd = 'codex' }
    else { $dir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }; $cmd = 'claude' }
    if ((Get-Command $cmd -ErrorAction SilentlyContinue) -or (Test-Path -LiteralPath $dir)) { [PSCustomObject]@{ Name = $Name; Path = (Join-Path $dir 'skills') } }
}
$sources = @($roots | ForEach-Object { Find-Skills $_ } | Sort-Object FullName -Unique)
if (!$sources) { throw "No project skills found under '$root'." }
$targets = switch ($Agent) {
    'Codex' { @(Target 'Codex') }
    'Claude' { @(Target 'Claude') }
    'All' { @(Target 'Codex'), @(Target 'Claude') }
    default { @(Target 'Codex'), @(Target 'Claude') }
}
$targets = @($targets | Where-Object { $_ })
if (!$targets) { throw 'No Codex or Claude Code installation detected.' }
$obsoleteDddSkills = @('ddd-action', 'ddd-application', 'ddd-domain', 'ddd-infrastructure', 'ddd-model', 'ddd-utils')
foreach ($target in $targets) {
    foreach ($name in $obsoleteDddSkills) {
        $installedSkill = Join-Path (Join-Path $target.Path $name) 'SKILL.md'
        if ((Test-Path -LiteralPath $installedSkill) -and
            (Select-String -LiteralPath $installedSkill -Pattern '^author: project-platform$' -Quiet -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath (Split-Path -Parent $installedSkill) -Recurse -Force
            Write-Output "Removed obsolete generated skill $name -> $($target.Name)"
        }
    }
}
foreach ($source in $sources) {
    foreach ($target in $targets) {
        $destination = Join-Path $target.Path $source.Directory.Name
        New-Item -ItemType Directory -Path $destination -Force | Out-Null
        Copy-Item -LiteralPath $source.FullName -Destination $destination -Force
        $design = Join-Path $source.Directory.FullName 'DESIGN.md'
        if (Test-Path -LiteralPath $design) { Copy-Item -LiteralPath $design -Destination $destination -Force }
        $rules = Join-Path $source.Directory.FullName 'rules'
        if (Test-Path -LiteralPath $rules) { Copy-Item -LiteralPath $rules -Destination $destination -Recurse -Force }
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $source.FullName).Hash
        Write-Output "Installed $($source.Directory.Name) -> $($target.Name) [$hash]"
    }
}
Write-Output "Installed $($sources.Count) project skill(s) for $($targets.Name -join ', ')."
