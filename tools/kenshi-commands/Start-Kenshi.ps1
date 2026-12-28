# Start-Kenshi: builds the local MeitouClient clone and starts the game. Dot-sourced by the Windows PowerShell and PowerShell 7
# profiles. Run-Kenshi is an alias.
#
#   Start-Kenshi                          Release build, then start
#   Start-Kenshi -Debug                   Debug build, then start
#   Start-Kenshi -NoBuild                 start the last build as it is
#   Start-Kenshi -Launcher                Release launcher (plays installed releases)
#   Start-Kenshi -Launcher -Debug         Debug launcher and Debug game (its Play starts the clone's Debug game)
#   Start-Kenshi -Continue                load the newest save
#   Start-Kenshi -Save 'Phoenix Glaives'  load a save by name (Tab completes) or folder path
#   Start-Kenshi -NewGame [-Start Wanderer]
#   Start-Kenshi -Engine Fork             switch the clone first: Fork, Upstream, Release (newest upstream tag) or a fork branch name
#   Start-Kenshi -Windowed -Log           bordered window; follow log.txt here until the game exits (Ctrl+C stops following only)
#   Start-Kenshi -Wait                    return when the game exits, with its exit code in $LASTEXITCODE
#   Start-Kenshi -ModsCfg <file>          another mods.cfg
#   Start-Kenshi -- --fps-limit 60        anything after the parameters goes to the game as is

$script:KenshiClone = "$env:USERPROFILE\source\repos\MeitouClient"
$script:KenshiSaves = "$env:LOCALAPPDATA\Meitou\save"

function Get-KenshiSwitchEngineScript {
    $preferred = "$env:USERPROFILE\source\repos\Formations\tools\Switch-Engine.ps1"
    if (Test-Path $preferred) { return $preferred }
    $any = Get-ChildItem "$env:USERPROFILE\source\repos\*\tools\Switch-Engine.ps1" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($any) { return $any.FullName }
    return $null
}

# Switches the clone with a mod repo's Switch-Engine.ps1. Returns $true on success.
function Switch-KenshiEngine([string]$Clone, [string]$Engine) {
    $script = Get-KenshiSwitchEngineScript
    if (-not $script) { Write-Error 'No tools\Switch-Engine.ps1 found in any repo under source\repos.'; return $false }

    $target = if ($Engine -in 'Fork', 'Upstream', 'Release') { @('-To', $Engine) } else { @('-Branch', $Engine) }
    powershell -NoProfile -ExecutionPolicy Bypass -File $script @target -Path $Clone | Out-Host
    return ($LASTEXITCODE -eq 0)
}

function Get-KenshiExe([string]$Clone, [string]$Configuration) {
    return Join-Path $Clone "src\Meitou.Game\bin\$Configuration\net11.0\MeitouClient.exe"
}

function Get-KenshiLauncherExe([string]$Clone, [string]$Configuration) {
    return Join-Path $Clone "launcher\Meitou.Launcher\bin\$Configuration\net11.0\meitou-launcher.exe"
}

function Get-KenshiRunning([string]$Exe) {
    $processName = [System.IO.Path]::GetFileNameWithoutExtension($Exe)
    return @(Get-Process $processName -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe })
}

# dotnet build of one project, refused while its exe is running. Returns $true on success.
function Invoke-KenshiProjectBuild([string]$Clone, [string]$Name, [string]$Project, [string]$Exe, [string]$Configuration) {
    $running = Get-KenshiRunning $Exe
    if ($running.Count -gt 0) {
        Write-Error "The $Configuration $Name is running (pid $($running.Id -join ', ')). Close it, or pass -NoBuild."
        return $false
    }
    Write-Host "== Building $Name ($Configuration)" -ForegroundColor Cyan
    dotnet build (Join-Path $Clone $Project) -c $Configuration -nologo -v minimal | Out-Host
    if ($LASTEXITCODE -ne 0) { Write-Error "Building $Name failed (exit $LASTEXITCODE)."; return $false }
    return $true
}

function Resolve-KenshiSave([string]$Save) {
    if (Test-Path -LiteralPath $Save -PathType Container) { return (Resolve-Path -LiteralPath $Save).Path }
    $named = Join-Path $script:KenshiSaves $Save
    if (Test-Path -LiteralPath $named -PathType Container) { return $named }
    return $null
}

function Get-KenshiGameArguments($Bound, [string]$SavePath, [string[]]$Extra) {
    $list = New-Object System.Collections.Generic.List[string]
    if ($SavePath) { $list.Add('--load'); $list.Add($SavePath) }
    if ($Bound.Continue) { $list.Add('--continue') }
    if ($Bound.NewGame) {
        $list.Add('--new-game')
        if ($Bound.Start) { $list.Add($Bound.Start) }
    }
    if ($Bound.Windowed) { $list.Add('--windowed') }
    if ($Bound.ModsCfg) { $list.Add('--mods-cfg'); $list.Add((Resolve-Path -LiteralPath $Bound.ModsCfg).Path) }
    foreach ($a in $Extra) { if ($a -ne '--') { $list.Add($a) } }
    return $list.ToArray()
}

# Quotes each argument for Start-Process, which joins them with spaces.
function ConvertTo-KenshiCommandLine([string[]]$Arguments) {
    $quoted = foreach ($a in $Arguments) { if ($a -match '[\s"]') { '"' + ($a -replace '"', '\"') + '"' } else { $a } }
    return ($quoted -join ' ')
}

# Prints log.txt as the game writes it, from the game's start until it exits.
function Watch-KenshiLog([System.Diagnostics.Process]$Process, [string]$Log, [datetime]$Since) {
    while (-not $Process.HasExited -and -not ((Test-Path $Log) -and (Get-Item $Log).LastWriteTime -ge $Since)) {
        Start-Sleep -Milliseconds 250
    }
    if (-not (Test-Path $Log)) { return }

    $stream = [System.IO.File]::Open($Log, 'Open', 'Read', 'ReadWrite, Delete')
    $reader = New-Object System.IO.StreamReader($stream)
    try {
        while ($true) {
            $line = $reader.ReadLine()
            if ($null -ne $line) { Write-Host $line; continue }
            if ($Process.HasExited) { break }
            Start-Sleep -Milliseconds 250
        }
    }
    finally {
        $reader.Dispose()
    }
}

function Start-Kenshi {
    # -Debug (Debug build) is the common parameter, read from $PSBoundParameters: a function can't declare its own.
    [CmdletBinding(DefaultParameterSetName = 'Title', PositionalBinding = $false)]
    param(
        # Release build (the default).
        [switch]$Release,

        # Start the Meitou launcher instead of the game.
        [Parameter(ParameterSetName = 'Title')]
        [switch]$Launcher,

        # Start the last build without building.
        [switch]$NoBuild,

        # Switch the clone first: Fork, Upstream, Release or a branch of the org fork.
        [ArgumentCompleter({ param($c, $p, $word) 'Fork', 'Upstream', 'Release' | Where-Object { $_ -like "$word*" } })]
        [string]$Engine,

        # A save's name under %LOCALAPPDATA%\Meitou\save, or a save folder.
        [Parameter(ParameterSetName = 'Save', Mandatory = $true)]
        [ArgumentCompleter({
            param($c, $p, $word)
            Get-ChildItem "$env:LOCALAPPDATA\Meitou\save" -Directory -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Where-Object { $_.Name -like "$word*" } |
                ForEach-Object { if ($_.Name -match '\s') { "'$($_.Name)'" } else { $_.Name } }
        })]
        [string]$Save,

        # Load the newest save.
        [Parameter(ParameterSetName = 'Continue', Mandatory = $true)]
        [switch]$Continue,

        # Start a new game.
        [Parameter(ParameterSetName = 'NewGame', Mandatory = $true)]
        [switch]$NewGame,

        # The new game's start, e.g. Wanderer.
        [Parameter(ParameterSetName = 'NewGame')]
        [string]$Start,

        # Bordered window instead of fullscreen.
        [switch]$Windowed,

        # A mods.cfg to use instead of the game's data\mods.cfg.
        [string]$ModsCfg,

        # Follow log.txt in this console until the game exits.
        [switch]$Log,

        # Return when the game exits.
        [switch]$Wait,

        # The MeitouClient clone.
        [string]$Path = $script:KenshiClone,

        # More game arguments, passed as they are.
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$GameArguments
    )

    $debugBuild = $PSBoundParameters.ContainsKey('Debug') -and [bool]$PSBoundParameters['Debug']
    $DebugPreference = 'SilentlyContinue'
    if ($Release -and $debugBuild) { Write-Error 'Pick one of -Release and -Debug.'; return }
    $configuration = if ($debugBuild) { 'Debug' } else { 'Release' }
    if ($Launcher -and ($Windowed -or $ModsCfg -or $Log)) { Write-Error '-Windowed, -ModsCfg and -Log are for the game, not -Launcher.'; return }

    if (-not (Test-Path (Join-Path $Path 'src\Meitou.Game'))) { Write-Error "No MeitouClient clone at $Path."; return }
    $Path = (Resolve-Path $Path).Path
    $exe = Get-KenshiExe $Path $configuration

    $savePath = $null
    if ($Save) {
        $savePath = Resolve-KenshiSave $Save
        if (-not $savePath) { Write-Error "No save '$Save' in $script:KenshiSaves."; return }
    }

    if ($Engine) {
        if (-not (Switch-KenshiEngine $Path $Engine)) { Write-Error "Switching the engine to $Engine failed."; return }
    }

    # The Debug launcher plays the clone's Debug game; the Release launcher plays installed releases only.
    $builds = @()
    if (-not $Launcher -or $configuration -eq 'Debug') { $builds += , @('MeitouClient', 'src\Meitou.Game', $exe) }
    $launcherExe = Get-KenshiLauncherExe $Path $configuration
    if ($Launcher) { $builds += , @('Meitou launcher', 'launcher\Meitou.Launcher', $launcherExe) }

    if (-not $NoBuild) {
        foreach ($b in $builds) {
            if (-not (Invoke-KenshiProjectBuild $Path $b[0] $b[1] $b[2] $configuration)) { return }
        }
    }

    if ($Launcher) { $exe = $launcherExe; $name = 'Meitou launcher' } else { $name = 'MeitouClient' }
    if (-not (Test-Path $exe)) { Write-Error "No $configuration build at $exe. Run without -NoBuild."; return }

    $arguments = if ($Launcher) { @($GameArguments | Where-Object { $_ -ne '--' }) }
                 else { Get-KenshiGameArguments $PSBoundParameters $savePath $GameArguments }
    $commit = (git -C $Path log -1 --format='%h %s' 2>$null)
    Write-Host "== Starting $name ($configuration, $commit) $($arguments -join ' ')" -ForegroundColor Cyan

    $since = Get-Date
    $startArgs = @{ FilePath = $exe; WorkingDirectory = (Split-Path $exe); PassThru = $true }
    if ($arguments.Count -gt 0) { $startArgs.ArgumentList = ConvertTo-KenshiCommandLine $arguments }
    $process = Start-Process @startArgs

    if ($Log) { Watch-KenshiLog $process (Join-Path (Split-Path $exe) 'log.txt') $since }
    if ($Wait -or $Log) {
        $process.WaitForExit()
        $global:LASTEXITCODE = $process.ExitCode
        Write-Host "== $name exited with code $($process.ExitCode)" -ForegroundColor Cyan
    }
}

Set-Alias Run-Kenshi Start-Kenshi
