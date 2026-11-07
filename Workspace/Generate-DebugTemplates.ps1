#requires -Version 7.2

Set-StrictMode -Version Latest

function New-DebugWorkspaceTemplates {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$AIAgentRoot)

    $files = [ordered]@{
        'Workspace\CurrentIssues\README.md' = @'
# Current issues

Create one Markdown file per active issue. Record symptoms, reproduction steps,
timestamps, relevant repositories, and evidence paths. Never paste credentials.
'@
        'Workspace\KnownFixes\README.md' = @'
# Known fixes

Store verified fixes only. Include the affected versions, evidence, exact change,
rollback procedure, and a command or test that proves the fix.
'@
        'Workspace\EnvironmentNotes.md' = @'
# Environment notes

Machine-specific notes belong here. The bootstrapper's machine-readable inventory
is in `..\Config\environment.json`. Do not copy access tokens, passwords, private
keys, browser cookies, or registry credentials into this file.
'@
        'Workspace\CurrentIssues.md' = @'
# Current issues index

| Issue | Status | Evidence | Next action |
|---|---|---|---|
'@
        'Workspace\KnownFixes.md' = @'
# Known fixes index

| Fix | Applies to | Verification | Last verified |
|---|---|---|---|
'@
        'Workspace\Sessions\SESSION-TEMPLATE.md' = @'
# Debug session

- Started (UTC):
- Operator:
- Goal:
- Affected project:
- Safety boundary / actions not authorized:

## Symptoms

## Evidence

| Timestamp | Source | Path or command | Finding |
|---|---|---|---|

## Hypotheses

## Changes made

## Verification

## Rollback

## Follow-up
'@
    }

    foreach ($relative in $files.Keys) {
        $path = Join-Path $AIAgentRoot $relative
        if ((Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -gt 0) { continue }
        if ($PSCmdlet.ShouldProcess($path, 'Create debug template')) {
            $parent = Split-Path -Parent $path
            if (-not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
            Set-Content -LiteralPath $path -Value $files[$relative].TrimStart() -Encoding utf8
        }
    }
}
