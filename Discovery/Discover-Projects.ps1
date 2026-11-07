#requires -Version 7.2

Set-StrictMode -Version Latest

function Get-DefaultProjectScanRoots {
    [CmdletBinding()]
    param()

    $names = @('Projects', 'Repos', 'Repositories', 'Development', 'Dev', 'Code', 'src')
    $results = [System.Collections.Generic.List[string]]::new()
    $userProfilePath = [Environment]::GetFolderPath('UserProfile')
    foreach ($name in $names) {
        $candidate = Join-Path $userProfilePath $name
        if (Test-Path -LiteralPath $candidate -PathType Container -ErrorAction SilentlyContinue) { $results.Add((Expand-NormalizedPath $candidate)) }
    }

    if ($IsWindows) {
        foreach ($drive in Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue) {
            if (-not $drive.Root -or $drive.Root.StartsWith('\\')) { continue }
            foreach ($name in $names) {
                $candidate = Join-Path $drive.Root $name
                if (Test-Path -LiteralPath $candidate -PathType Container -ErrorAction SilentlyContinue) { $results.Add((Expand-NormalizedPath $candidate)) }
            }
        }
    }
    return @($results | Select-Object -Unique)
}

function Test-ProjectDirectory {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (Test-Path -LiteralPath (Join-Path $Path '.git') -ErrorAction SilentlyContinue) { return $true }
    $markers = @(
        'package.json', 'pyproject.toml', 'requirements.txt', 'Cargo.toml',
        'go.mod', 'Dockerfile', 'compose.yaml', 'compose.yml',
        'docker-compose.yml', 'docker-compose.yaml', '*.sln'
    )
    foreach ($marker in $markers) {
        if (Get-ChildItem -LiteralPath $Path -Filter $marker -File -ErrorAction SilentlyContinue | Select-Object -First 1) { return $true }
    }
    return $false
}

function Find-ProjectRoots {
    [CmdletBinding()]
    param(
        [string[]]$ScanRoot,
        [ValidateRange(0, 8)][int]$MaxDepth = 3,
        [ValidateRange(1, 10000)][int]$MaximumDirectories = 2500
    )

    $excludedNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    @('.git', '.svn', '.hg', 'node_modules', '.venv', 'venv', '__pycache__', 'dist', 'build', 'target', '.next', '.cache', '$Recycle.Bin', 'System Volume Information') | ForEach-Object { $null = $excludedNames.Add($_) }
    $found = [System.Collections.Generic.List[string]]::new()
    $visited = 0

    foreach ($rootInput in @($ScanRoot | Where-Object { $_ })) {
        try { $root = Expand-NormalizedPath $rootInput } catch { continue }
        if (-not (Test-Path -LiteralPath $root -PathType Container -ErrorAction SilentlyContinue)) { continue }

        $queue = [System.Collections.Generic.Queue[object]]::new()
        $queue.Enqueue([pscustomobject]@{ Path = $root; Depth = 0 })
        while ($queue.Count -gt 0 -and $visited -lt $MaximumDirectories) {
            $current = $queue.Dequeue()
            $visited++
            $isProject = Test-ProjectDirectory -Path $current.Path
            if ($isProject) {
                $found.Add($current.Path)
                if (Test-Path -LiteralPath (Join-Path $current.Path '.git') -ErrorAction SilentlyContinue) { continue }
            }
            if ($current.Depth -ge $MaxDepth) { continue }

            foreach ($child in Get-ChildItem -LiteralPath $current.Path -Directory -Force -ErrorAction SilentlyContinue) {
                if ($excludedNames.Contains($child.Name)) { continue }
                if (($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $queue.Enqueue([pscustomobject]@{ Path = $child.FullName; Depth = $current.Depth + 1 })
            }
        }
    }
    return @($found | Sort-Object -Unique)
}

function Resolve-ProjectRoots {
    [CmdletBinding()]
    param(
        [string[]]$ExplicitRoot = @(),
        [switch]$Scan,
        [int]$MaxDepth = 3
    )

    $roots = [System.Collections.Generic.List[string]]::new()
    foreach ($path in @($ExplicitRoot | Where-Object { $_ })) {
        try { $normalized = Expand-NormalizedPath $path } catch { continue }
        if (Test-Path -LiteralPath $normalized -PathType Container -ErrorAction SilentlyContinue) { $roots.Add($normalized) }
    }
    if ($Scan) {
        $scanRoots = @(Get-DefaultProjectScanRoots)
        foreach ($path in Find-ProjectRoots -ScanRoot $scanRoots -MaxDepth $MaxDepth) { $roots.Add($path) }
    }
    return @($roots | Sort-Object -Unique)
}

function Get-ProjectManifestInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProjectPath,
        [ValidateRange(0, 5)][int]$MaxDepth = 3
    )

    $manifestTypes = [ordered]@{
        'package.json' = 'Node.js'
        'pnpm-workspace.yaml' = 'Node.js workspace'
        'package-lock.json' = 'npm lockfile'
        'yarn.lock' = 'Yarn lockfile'
        'pyproject.toml' = 'Python'
        'requirements.txt' = 'Python requirements'
        'uv.lock' = 'uv lockfile'
        'Pipfile' = 'Python Pipenv'
        'Cargo.toml' = 'Rust'
        'go.mod' = 'Go'
        'Dockerfile' = 'Docker'
        'compose.yaml' = 'Docker Compose'
        'compose.yml' = 'Docker Compose'
        'docker-compose.yaml' = 'Docker Compose'
        'docker-compose.yml' = 'Docker Compose'
        'global.json' = '.NET SDK'
    }
    $extensionTypes = [ordered]@{
        '.sln' = '.NET solution'
        '.csproj' = '.NET project'
        '.fsproj' = '.NET project'
    }
    $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    @('.git', 'node_modules', '.venv', 'venv', '__pycache__', 'dist', 'build', 'target', '.next', '.cache') |
        ForEach-Object { $null = $excluded.Add($_) }
    $items = [System.Collections.Generic.List[object]]::new()
    $queue = [System.Collections.Generic.Queue[object]]::new()
    $queue.Enqueue([pscustomobject]@{ Path = $ProjectPath; Depth = 0 })

    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        foreach ($file in Get-ChildItem -LiteralPath $current.Path -File -Force -ErrorAction SilentlyContinue) {
            $type = if ($manifestTypes.Contains($file.Name)) {
                $manifestTypes[$file.Name]
            } elseif ($extensionTypes.Contains($file.Extension)) {
                $extensionTypes[$file.Extension]
            } else { $null }
            if (-not $type) { continue }
            $items.Add([pscustomobject]@{
                type = $type
                path = $file.FullName
                relativePath = $file.FullName.Substring($ProjectPath.Length).TrimStart('\', '/')
            })
        }
        if ($current.Depth -ge $MaxDepth) { continue }
        foreach ($directory in Get-ChildItem -LiteralPath $current.Path -Directory -Force -ErrorAction SilentlyContinue) {
            if ($excluded.Contains($directory.Name)) { continue }
            if (($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            $queue.Enqueue([pscustomobject]@{ Path = $directory.FullName; Depth = $current.Depth + 1 })
        }
    }
    return @($items | Sort-Object path -Unique)
}

function Get-ProjectInventory {
    [CmdletBinding()]
    param(
        [string[]]$ProjectRoot = @(),
        [string[]]$ScanRoot = @(),
        [ValidateRange(0, 8)][int]$MaxDepth = 4
    )

    $roots = [System.Collections.Generic.List[string]]::new()
    $explicitSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($inputPath in @($ProjectRoot | Where-Object { $_ })) {
        $normalized = Expand-NormalizedPath $inputPath
        if (-not (Test-Path -LiteralPath $normalized -PathType Container -ErrorAction SilentlyContinue)) {
            Write-BootstrapLog -Level WARN -Message "Explicit project root does not exist and was skipped: $normalized"
            continue
        }
        $roots.Add($normalized)
        $null = $explicitSet.Add($normalized)
    }
    foreach ($path in Find-ProjectRoots -ScanRoot $ScanRoot -MaxDepth $MaxDepth) { $roots.Add($path) }

    $inventory = foreach ($path in @($roots | Sort-Object -Unique)) {
        $manifests = @(Get-ProjectManifestInventory -ProjectPath $path -MaxDepth ([Math]::Min($MaxDepth, 3)))
        $gitMarker = Join-Path $path '.git'
        $isGit = Test-Path -LiteralPath $gitMarker -ErrorAction SilentlyContinue
        $branch = $null
        if ($isGit) {
            $git = Get-FirstCommand -Name @('git.exe', 'git')
            if ($git) {
                $result = Invoke-LoggedCommand -FilePath $git.Path -ArgumentList @('-C', $path, 'branch', '--show-current') -IgnoreFailure -Quiet
                if ($result.Success) { $branch = (@($result.Output) | Select-Object -First 1) }
            }
        }
        [pscustomobject]@{
            name = Split-Path -Leaf $path
            path = $path
            isGitRepository = [bool]$isGit
            gitBranch = $branch
            types = @($manifests.type | Sort-Object -Unique)
            manifests = $manifests
            discovery = if ($explicitSet.Contains($path)) { 'Explicit' } else { 'Scan' }
        }
    }
    return @($inventory)
}
