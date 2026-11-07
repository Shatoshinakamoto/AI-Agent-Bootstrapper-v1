#requires -Version 5.1

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'This compatibility test must run in Windows PowerShell 5.1.'
}

$repositoryRoot = Split-Path $PSScriptRoot -Parent
$testRoot = Join-Path $env:TEMP 'AI-Agent-Launcher-WhatIf'
$output = @(& (Join-Path $repositoryRoot 'Bootstrap.ps1') -AIAgentRoot $testRoot -NonInteractive -WhatIf *>&1 | ForEach-Object { $_.ToString() })
$exitCode = $LASTEXITCODE
if ($exitCode -notin @(0, $null)) {
    throw "Compatibility launcher returned exit code $exitCode.`n$($output -join [Environment]::NewLine)"
}
$text = $output -join [Environment]::NewLine
if ($text -notmatch 'Relaunching in PowerShell') {
    throw "Compatibility launcher did not relaunch into pwsh.`n$text"
}
if ($text -notmatch 'WHAT IF: AI-Agent root would be') {
    throw "PowerShell 7 core did not receive the forwarded WhatIf parameters.`n$text"
}
Write-Host 'PASS: Windows PowerShell 5.1 launcher found pwsh and forwarded parameters safely.' -ForegroundColor Green
