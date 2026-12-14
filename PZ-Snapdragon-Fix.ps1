<#
.SYNOPSIS
    Fixes Project Zomboid's graphics corruption on Snapdragon (Windows on Arm) PCs.

.DESCRIPTION
    On Snapdragon PCs, Windows runs the game's OpenGL through Direct3D 12 (OpenGLOn12). There, the game's
    textures fail to load once it uses about 4 GB of graphics memory: the world shows sprite sheets, black
    areas and checkerboards, then freezes. This script puts Mesa's OpenGL (from mesa-dist-win) into the
    game folder; with the Steam launch option below, Mesa's "zink" driver runs OpenGL on Qualcomm's native
    Vulkan driver instead, which does not have that limit.

    It changes nothing outside the game folder: two files are added there, and Uninstall removes them.
    The Mesa files are downloaded from the official mesa-dist-win release on GitHub and checked against
    fixed SHA256 hashes before they are used.

    After Install, set the game's Launch Options in Steam (the script copies the line to the clipboard):
        cmd /c "set GALLIUM_DRIVER=zink&& set mesa_glthread=true&& %command%"

.NOTES
    Copyright (c) 2026 The PZ-Snapdragon-Fix contributors. MIT license (see LICENSE in the repository).
    Mesa is MIT-licensed by the Mesa project; this script downloads it and does not include it.
    The fix was found and shared by u/SenatorOfBiscuits in this Reddit post; this script automates
    their steps:
    https://www.reddit.com/r/projectzomboid/comments/1yas0y2/instructions_for_arm64_users_snapdragon_win11/

.PARAMETER Action
    Install (default), Uninstall, Status, or Launch (start the game with the settings, without Steam).

.PARAMETER GameDir
    The Project Zomboid folder. Found through Steam's library list if not given.

.PARAMETER Version
    The mesa-dist-win release to install (default 26.3.1). Only versions whose SHA256 hashes are pinned
    in this script are accepted; any other version is refused before anything is downloaded.

.PARAMETER Force
    Install even if no Qualcomm Adreno GPU is found.

.PARAMETER NoPause
    Do not wait for Enter before closing.
#>
[CmdletBinding()]
param(
    [ValidateSet('Install', 'Uninstall', 'Status', 'Launch')][string]$Action = 'Install',
    [string]$GameDir,
    [string]$Version = '26.3.1',
    [switch]$Force,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'

$AppId = '108600'
$LaunchOption = 'cmd /c "set GALLIUM_DRIVER=zink&& set mesa_glthread=true&& %command%"'

# mesa-dist-win releases this script trusts: the archive and the two files taken from its x64 folder.
$Pinned = @{
    '26.3.1' = @{
        Archive = '64E84CF13D67DD354640BF443ED0445E6A83AFD06A5729F0750B3744D633B3F1'
        Files   = [ordered]@{
            'opengl32.dll'       = '2AE2472A335B400BBC0D16B99981FEACB3A7653EB4ADD6F694AC0E6D6351BBB3'
            'libgallium_wgl.dll' = '8F6A0670AAF73604EA0AD8241AF583A4EBC21D8A0C112102FAFE2BF7695EF6C4'
        }
    }
}

function Get-Sha256([string]$Path) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash }

# The Project Zomboid folder from Steam's library list, or $null.
function Find-GameDir {
    $steam = (Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { return $null }
    $steam = $steam -replace '/', '\'
    $libraries = @($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        foreach ($match in [regex]::Matches((Get-Content -Raw -LiteralPath $vdf), '"path"\s+"([^"]+)"')) {
            $libraries += ($match.Groups[1].Value -replace '\\\\', '\')
        }
    }
    foreach ($library in ($libraries | Select-Object -Unique)) {
        $manifest = Join-Path $library "steamapps\appmanifest_$AppId.acf"
        if (Test-Path -LiteralPath $manifest) {
            $match = [regex]::Match((Get-Content -Raw -LiteralPath $manifest), '"installdir"\s+"([^"]+)"')
            if ($match.Success) { return (Join-Path $library ('steamapps\common\' + $match.Groups[1].Value)) }
        }
    }
    return $null
}

function Resolve-GameDir {
    $dir = if ($GameDir) { $GameDir } else { Find-GameDir }
    if (-not $dir) { throw 'Project Zomboid was not found in your Steam libraries. Give the folder with -GameDir.' }
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'ProjectZomboid64.exe'))) {
        throw "ProjectZomboid64.exe is not in '$dir'. Give the game folder with -GameDir."
    }
    return $dir
}

function Assert-GameStopped {
    if (Get-Process -Name ProjectZomboid64 -ErrorAction SilentlyContinue) { throw 'Project Zomboid is running. Close it first.' }
}

# 'missing', the pinned version whose file it is, or 'other' (a file this script did not install).
function Get-FileState([string]$Path, [string]$Name) {
    if (-not (Test-Path -LiteralPath $Path)) { return 'missing' }
    $hash = Get-Sha256 $Path
    foreach ($version in $Pinned.Keys) {
        if ($Pinned[$version].Files[$Name] -eq $hash) { return $version }
    }
    return 'other'
}

function Invoke-Install([string]$Dir) {
    $release = $Pinned[$Version]
    Assert-GameStopped
    if ((Get-CimInstance Win32_Processor | Select-Object -First 1).Architecture -ne 12) {
        throw 'This PC does not run Windows on Arm. The fix is only for Snapdragon PCs.'
    }
    if (-not $Force -and -not (Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'Adreno' })) {
        throw 'No Qualcomm Adreno GPU found. The fix is for Snapdragon PCs; use -Force to install anyway.'
    }
    if (-not (Get-Command tar.exe -ErrorAction SilentlyContinue)) { throw 'tar.exe (part of Windows 11) was not found.' }

    $installed = $true
    foreach ($name in $release.Files.Keys) {
        $state = Get-FileState (Join-Path $Dir $name) $name
        if ($state -eq 'other') { throw "$name in the game folder is a different file. Not replacing it; move it away first." }
        if ($state -ne $Version) { $installed = $false }
    }
    if ($installed) {
        Write-Host "Already installed (Mesa $Version)." -ForegroundColor Green
        return
    }

    $work = Join-Path $env:TEMP ('pz-snapdragon-fix-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $archiveName = "mesa3d-$Version-release-msvc.7z"
        $archive = Join-Path $work $archiveName
        $url = "https://github.com/pal1000/mesa-dist-win/releases/download/$Version/$archiveName"
        Write-Host "Downloading $url"
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'  # Windows PowerShell downloads far slower with the progress bar
        Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing
        if ((Get-Sha256 $archive) -ne $release.Archive) { throw 'The downloaded archive does not match the expected SHA256. Nothing was installed.' }

        $extract = Join-Path $work 'extract'
        New-Item -ItemType Directory -Path $extract | Out-Null
        & tar.exe -xf $archive -C $extract
        if ($LASTEXITCODE -ne 0) { throw 'Extracting the archive failed. Nothing was installed.' }
        foreach ($name in $release.Files.Keys) {
            $source = Join-Path $extract "x64\$name"
            if (-not (Test-Path -LiteralPath $source) -or (Get-Sha256 $source) -ne $release.Files[$name]) {
                throw "x64\$name in the archive is missing or does not match the expected SHA256. Nothing was installed."
            }
        }
        foreach ($name in $release.Files.Keys) {
            Copy-Item -LiteralPath (Join-Path $extract "x64\$name") -Destination (Join-Path $Dir $name) -Force
            Write-Host "Installed $name"
        }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host "Installed Mesa $Version into $Dir" -ForegroundColor Green
}

function Show-LaunchOption {
    Write-Host ''
    Write-Host 'Last step, in Steam: Project Zomboid > gear icon > Properties > Launch Options. Paste:' -ForegroundColor Yellow
    Write-Host "    $LaunchOption"
    try {
        Set-Clipboard -Value $LaunchOption
        Write-Host '(It is on your clipboard.)'
    } catch {
        # Clipboard not available (e.g. a remote session); the line above is enough.
    }
}

function Invoke-Uninstall([string]$Dir) {
    Assert-GameStopped
    foreach ($name in $Pinned[$Version].Files.Keys) {
        $path = Join-Path $Dir $name
        $state = Get-FileState $path $name
        if ($state -eq 'missing') { Write-Host "$name is not in the game folder." }
        elseif ($state -eq 'other') { Write-Host "$name is not a file this script installs; left alone." }
        else {
            Remove-Item -LiteralPath $path
            Write-Host "Removed $name"
        }
    }
    Write-Host ''
    Write-Host 'Also clear the Launch Options in Steam (Project Zomboid > Properties).' -ForegroundColor Yellow
}

function Show-Status([string]$Dir) {
    Write-Host "Game folder: $Dir"
    foreach ($name in $Pinned[$Version].Files.Keys) {
        $state = Get-FileState (Join-Path $Dir $name) $name
        $text = switch ($state) {
            'missing' { 'not installed' }
            'other' { 'a different file (not from this script)' }
            default { "installed (Mesa $state)" }
        }
        Write-Host ("  {0,-20} {1}" -f $name, $text)
    }
}

function Invoke-Launch([string]$Dir) {
    Assert-GameStopped
    foreach ($name in $Pinned[$Version].Files.Keys) {
        if ((Get-FileState (Join-Path $Dir $name) $name) -in @('missing', 'other')) { throw 'The fix is not installed. Run Install first.' }
    }
    # Set for this script's process only; the game inherits them.
    $env:GALLIUM_DRIVER = 'zink'
    $env:mesa_glthread = 'true'
    Start-Process -FilePath (Join-Path $Dir 'ProjectZomboid64.exe') -WorkingDirectory $Dir
    Write-Host 'Started Project Zomboid with GALLIUM_DRIVER=zink and mesa_glthread=true.'
}

$exitCode = 0
try {
    if (-not $Pinned.ContainsKey($Version)) { throw "Version $Version is not one this script knows. Known: $($Pinned.Keys -join ', ')." }
    $dir = Resolve-GameDir
    switch ($Action) {
        'Install' { Invoke-Install $dir; Show-LaunchOption }
        'Uninstall' { Invoke-Uninstall $dir }
        'Status' { Show-Status $dir }
        'Launch' { Invoke-Launch $dir }
    }
} catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    $exitCode = 1
}
if (-not $NoPause) { Read-Host 'Press Enter to close' | Out-Null }
exit $exitCode
