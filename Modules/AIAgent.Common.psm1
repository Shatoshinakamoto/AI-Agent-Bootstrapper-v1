#requires -Version 7.2

Set-StrictMode -Version Latest

$script:BootstrapLogPath = $null

function Set-BootstrapLogPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        $null = New-Item -ItemType Directory -Path $parent -Force
    }
    $script:BootstrapLogPath = [System.IO.Path]::GetFullPath($Path)
}

function Start-BootstrapLogging {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    Set-BootstrapLogPath -Path $Path
    Write-BootstrapLog -Level INFO -Message "Bootstrap log started: $Path"
}

function Stop-BootstrapLogging {
    [CmdletBinding()]
    param()
    if ($script:BootstrapLogPath) {
        Write-BootstrapLog -Level INFO -Message 'Bootstrap log stopped.'
        $script:BootstrapLogPath = $null
    }
}

function Write-StageHeader {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    Write-Host "`n=== $Name ===" -ForegroundColor Magenta
    Write-BootstrapLog -Level INFO -Message "STAGE: $Name" -NoConsole
}

function Write-BootstrapLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet('DEBUG', 'INFO', 'SUCCESS', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [switch]$NoConsole
    )

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
    $line = "[$timestamp] [$Level] $Message"
    if ($script:BootstrapLogPath) {
        try { Add-Content -LiteralPath $script:BootstrapLogPath -Value $line -Encoding utf8 } catch { }
    }

    if (-not $NoConsole) {
        $color = switch ($Level) {
            'DEBUG'   { 'DarkGray' }
            'SUCCESS' { 'Green' }
            'WARN'    { 'Yellow' }
            'ERROR'   { 'Red' }
            default   { 'Cyan' }
        }
        Write-Host $line -ForegroundColor $color
    }
}

function Test-IsWindowsPlatform {
    [CmdletBinding()]
    param()
    return [bool]$IsWindows
}

function Test-IsAdministrator {
    [CmdletBinding()]
    param()

    if (-not $IsWindows) { return $false }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-InteractiveSession {
    [CmdletBinding()]
    param()

    try {
        return -not [Console]::IsInputRedirected -and [Environment]::UserInteractive
    } catch {
        return $false
    }
}

function Read-YesNo {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [bool]$Default = $false,
        [switch]$NonInteractive
    )

    if ($NonInteractive -or -not (Test-InteractiveSession)) { return $Default }
    $suffix = if ($Default) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $answer = (Read-Host "$Prompt $suffix").Trim()
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
        switch -Regex ($answer) {
            '^(y|yes)$' { return $true }
            '^(n|no)$'  { return $false }
            default     { Write-Host 'Please enter Y or N.' -ForegroundColor Yellow }
        }
    }
}

function Confirm-BootstrapAction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Message,
        [switch]$DefaultNo,
        [switch]$NonInteractive,
        [switch]$Force
    )
    if ($Force) { return $true }
    return Read-YesNo -Prompt $Message -Default:(-not $DefaultNo) -NonInteractive:$NonInteractive
}

function Expand-NormalizedPath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $expanded = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
    if ($expanded.StartsWith('~')) {
        $homePath = [Environment]::GetFolderPath('UserProfile')
        $expanded = Join-Path $homePath ($expanded.Substring(1).TrimStart('\', '/'))
    }
    $fullPath = [System.IO.Path]::GetFullPath($expanded)
    $pathRoot = [System.IO.Path]::GetPathRoot($fullPath)
    if ($pathRoot -and $fullPath.TrimEnd('\', '/') -eq $pathRoot.TrimEnd('\', '/')) { return $pathRoot }
    return $fullPath.TrimEnd('\', '/')
}

function Test-SafeAIAgentRoot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    try { $full = Expand-NormalizedPath -Path $Path } catch { return $false }
    if ([string]::IsNullOrWhiteSpace($full)) { return $false }
    if (Test-Path -LiteralPath $full -PathType Leaf) { return $false }

    $root = [System.IO.Path]::GetPathRoot($full)
    if ($root -and $full.TrimEnd('\', '/') -eq $root.TrimEnd('\', '/')) { return $false }

    if ($IsWindows) {
        if ($full.StartsWith('\\')) { return $false }
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { return $false }
        $blocked = @(
            $env:WINDIR,
            $env:ProgramFiles,
            ${env:ProgramFiles(x86)},
            $env:ProgramData
        ) | Where-Object { $_ } | ForEach-Object { (Expand-NormalizedPath $_).ToLowerInvariant() }
        $candidate = $full.ToLowerInvariant()
        foreach ($item in $blocked) {
            if ($candidate -eq $item -or $candidate.StartsWith("$item\")) { return $false }
        }
    }
    return $true
}

function Confirm-SafeAIAgentRoot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-SafeAIAgentRoot -Path $Path)) {
        throw "Unsafe or invalid AI-Agent root: '$Path'. Choose an available, non-system directory below a drive root."
    }
    return Expand-NormalizedPath -Path $Path
}

function Resolve-AIAgentRoot {
    [CmdletBinding()]
    param(
        [string]$RequestedPath,
        [switch]$NonInteractive
    )

    if ($RequestedPath) {
        if (-not (Test-SafeAIAgentRoot -Path $RequestedPath)) {
            throw "Unsafe or invalid AI-Agent root: '$RequestedPath'. Choose a non-system directory below a drive root."
        }
        return Expand-NormalizedPath -Path $RequestedPath
    }

    $choices = [System.Collections.Generic.List[string]]::new()
    if ($IsWindows) {
        foreach ($driveLetter in 'C', 'D', 'E') {
            if (Test-Path -LiteralPath "${driveLetter}:\") { $choices.Add("${driveLetter}:\AI-Agent") }
        }
    } else {
        $choices.Add((Join-Path ([Environment]::GetFolderPath('UserProfile')) 'AI-Agent'))
    }

    if ($NonInteractive -or -not (Test-InteractiveSession)) { return $choices[0] }

    Write-Host "`nSelect the AI-Agent workspace location:" -ForegroundColor Cyan
    for ($index = 0; $index -lt $choices.Count; $index++) {
        Write-Host ("  [{0}] {1}" -f ($index + 1), $choices[$index])
    }
    Write-Host ("  [{0}] Custom path" -f ($choices.Count + 1))

    while ($true) {
        $raw = Read-Host 'Selection'
        $number = 0
        if (-not [int]::TryParse($raw, [ref]$number) -or $number -lt 1 -or $number -gt ($choices.Count + 1)) {
            Write-Host 'Choose one of the listed numbers.' -ForegroundColor Yellow
            continue
        }
        $selected = if ($number -eq ($choices.Count + 1)) { Read-Host 'Custom absolute path' } else { $choices[$number - 1] }
        if (Test-SafeAIAgentRoot -Path $selected) { return Expand-NormalizedPath -Path $selected }
        Write-Host 'That path is unsafe or invalid. Do not use a drive root or Windows/Program Files/ProgramData.' -ForegroundColor Red
    }
}

function Save-JsonFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$InputObject,
        [Parameter(Mandatory)][string]$Path,
        [ValidateRange(2, 100)][int]$Depth = 20
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $parent = Split-Path -Parent $fullPath
    if (-not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $temporary = Join-Path $parent ('.{0}.{1}.tmp' -f ([System.IO.Path]::GetFileName($fullPath)), [guid]::NewGuid().ToString('N'))
    try {
        $InputObject | ConvertTo-Json -Depth $Depth | Set-Content -LiteralPath $temporary -Encoding utf8
        Move-Item -LiteralPath $temporary -Destination $fullPath -Force
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
    }
}

function Read-JsonFile {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json -Depth 100
}

function Get-FirstCommand {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Name)

    foreach ($candidate in $Name) {
        $command = Get-Command $candidate -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) {
            $source = if ($command.Source) { $command.Source } elseif ($command.Path) { $command.Path } else { $command.Definition }
            return [pscustomobject]@{
                Name = $command.Name
                Path = $source
                CommandType = $command.CommandType.ToString()
                Version = if ($command.Version) { $command.Version.ToString() } else { $null }
            }
        }
    }
    return $null
}

function Update-ProcessPath {
    [CmdletBinding()]
    param()

    if (-not $IsWindows) { return }
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($machine, $user, $env:Path) -join ';'
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $normalized = foreach ($part in ($parts -split ';')) {
        $trimmed = $part.Trim()
        if ($trimmed -and $seen.Add($trimmed)) { $trimmed }
    }
    $env:Path = $normalized -join ';'
}

function Invoke-LoggedCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory,
        [int[]]$AllowedExitCode = @(0),
        [switch]$IgnoreFailure,
        [switch]$Quiet
    )

    $displayArgs = $ArgumentList | ForEach-Object {
        if ($_ -match '\s') { '"{0}"' -f ($_ -replace '"', '\"') } else { $_ }
    }
    Write-BootstrapLog -Level DEBUG -Message ("Executing: {0} {1}" -f $FilePath, ($displayArgs -join ' ')) -NoConsole:$Quiet

    $oldLocation = $null
    try {
        if ($WorkingDirectory) {
            $oldLocation = Get-Location
            Set-Location -LiteralPath $WorkingDirectory
        }
        $output = & $FilePath @ArgumentList 2>&1 | ForEach-Object { $_.ToString() }
        $exitCode = if ($null -eq $LASTEXITCODE) { 0 } else { [int]$LASTEXITCODE }
        foreach ($line in $output) { Write-BootstrapLog -Level DEBUG -Message $line -NoConsole:$Quiet }
        $success = $AllowedExitCode -contains $exitCode
        if (-not $success -and -not $IgnoreFailure) {
            throw "Command failed with exit code $exitCode`: $FilePath $($displayArgs -join ' ')"
        }
        return [pscustomobject]@{ Success = $success; ExitCode = $exitCode; Output = @($output) }
    } catch {
        Write-BootstrapLog -Level ERROR -Message $_.Exception.Message -NoConsole:$Quiet
        if (-not $IgnoreFailure) { throw }
        return [pscustomobject]@{ Success = $false; ExitCode = -1; Output = @($_.Exception.Message) }
    } finally {
        if ($oldLocation) { Set-Location -LiteralPath $oldLocation }
    }
}

function Copy-DirectoryContent {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination
    )

    if (-not (Test-Path -LiteralPath $Source -PathType Container)) { return }
    $sourceFull = [IO.Path]::GetFullPath($Source).TrimEnd('\', '/')
    $destinationFull = [IO.Path]::GetFullPath($Destination).TrimEnd('\', '/')
    if ($sourceFull -eq $destinationFull) { return }
    if ($PSCmdlet.ShouldProcess($Destination, "Copy files from $Source")) {
        $null = New-Item -ItemType Directory -Path $Destination -Force
        Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $Destination -Recurse -Force
        }
    }
}

function ConvertTo-SafeFileName {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Value)

    $invalid = [Regex]::Escape((-join [System.IO.Path]::GetInvalidFileNameChars()))
    $result = [Regex]::Replace($Value, "[$invalid]", '-').Trim('-', ' ')
    if (-not $result) { return 'item' }
    return $result
}

function Get-FileSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function ConvertTo-VersionSafe {
    [CmdletBinding()]
    param([AllowNull()][string]$Value)
    if (-not $Value) { return $null }
    $match = [regex]::Match($Value, '(?<v>\d+(?:\.\d+){1,3})')
    if (-not $match.Success) { return $null }
    try { return [version]$match.Groups['v'].Value } catch { return $null }
}

Export-ModuleMember -Function @(
    'Set-BootstrapLogPath', 'Start-BootstrapLogging', 'Stop-BootstrapLogging',
    'Write-BootstrapLog', 'Write-StageHeader', 'Test-IsWindowsPlatform',
    'Test-IsAdministrator', 'Test-InteractiveSession', 'Read-YesNo', 'Confirm-BootstrapAction',
    'Expand-NormalizedPath', 'Test-SafeAIAgentRoot', 'Confirm-SafeAIAgentRoot', 'Resolve-AIAgentRoot',
    'Save-JsonFile', 'Read-JsonFile', 'Get-FirstCommand', 'Update-ProcessPath',
    'Invoke-LoggedCommand', 'Copy-DirectoryContent', 'ConvertTo-SafeFileName',
    'Get-FileSha256', 'ConvertTo-VersionSafe'
)
