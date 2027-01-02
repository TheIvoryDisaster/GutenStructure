# Update-KenshiMod: pulls every Kenshi mod repo in the repos folder, one at a time, and builds and installs
# the ones that took real changes. Dot-sourced by the Windows PowerShell and PowerShell 7 profiles.
#
# A repo counts when it is a Meitou mod repo (an engine submodule from MeitouClient, or a top-level folder with meitou.json),
# when its origin's owner is one of -Owner (default $env:KENSHI_MOD_OWNERS, comma separated, else the Meitou-Modding-Ecosystem
# org), or when it is GutenStructure (these commands). A pull that brings only engine moves (github-actions "Move the engine to
# Meitou ..." commits, nightly or release, and their bot merges, touching nothing but the engine submodule) is not built:
# Directory.Build.rsp stamps the engine references at the mod's floor, so the built mod is the same whatever the pin.
#
# Before pulling, each repo is switched to its integration branch: beta where origin has one, else fork (the engine
# clone), else origin's default branch. A repo with uncommitted changes, or whose branch is checked out in another
# worktree, is left alone and skipped.
#
# Builds are throttled by default so a long run doesn't hold the whole CPU at full load: each build runs on the
# first -BuildThreads logical processors (default two thirds of them, 16 of 24 on the i9-12900K) at below-normal
# priority, MSBuild builds at most half that many projects at once with no shared compiler server or reused nodes
# (those would escape the limit), and
# there is a -CooldownSeconds pause after each build. -FullSpeed builds as before: every core, normal priority.
#
# A running game stops the run only when it is the player's own: a test copy (a game folder with a meitou-test-copy file
# beside MeitouClient.exe, as agents' test setups make) locks none of the files built or installed here. A mod whose
# installed DLL is still locked is skipped and named in the summary.
#
#   Update-KenshiMod                 every matching repo under $env:USERPROFILE\source\repos
#   Update-KenshiMod -Force          build every matching repo, changed or not
#   Update-KenshiMod -FullSpeed      no throttling (also the stress test after hardware changes)
#   Update-KenshiMod -Root D:\repos  another repos folder
#   Update-KenshiMod -Owner MyName,Meitou-Modding-Ecosystem   every repo of these GitHub owners too

# The GitHub owners whose every repo counts: -Owner, else $env:KENSHI_MOD_OWNERS (comma separated), else the org.
function Get-KenshiModOwners([string[]]$Owner) {
    if ($Owner) { return @($Owner | Where-Object { $_ }) }
    if ($env:KENSHI_MOD_OWNERS) { return @($env:KENSHI_MOD_OWNERS -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    return @('Meitou-Modding-Ecosystem')
}

function Test-KenshiModRepoUrl([string]$Url, [string[]]$Owners = (Get-KenshiModOwners)) {
    if (-not $Url) { return $false }
    if ($Url -match '(?i)/GutenStructure(\.git)?/?$') { return $true }
    foreach ($owner in $Owners) {
        if ($Url -match ('(?i)github\.com[/:]' + [regex]::Escape($owner) + '/')) { return $true }
    }
    return $false
}

# A Meitou mod repo whoever owns it: its engine submodule comes from MeitouClient, or a top-level folder holds meitou.json.
function Test-KenshiModRepoFolder([string]$Path) {
    $modules = Join-Path $Path '.gitmodules'
    if ((Test-Path $modules) -and (Get-Content $modules -Raw) -match '(?i)/MeitouClient[A-Za-z]*(\.git)?(\s|$)') { return $true }
    foreach ($dir in Get-ChildItem -Directory -Path $Path -ErrorAction SilentlyContinue) {
        if ($dir.Name -ne 'engine' -and (Test-Path (Join-Path $dir.FullName 'meitou.json'))) { return $true }
    }
    return $false
}

# True when old..new holds nothing but engine moves (nightly or release).
function Test-KenshiEngineMovesOnly([string]$Repo, [string]$Old, [string]$New) {
    $paths = @(git -C $Repo diff --name-only $Old $New)
    if ($paths.Count -eq 0) { return $true }
    if (@($paths | Where-Object { $_ -ne 'engine' }).Count -gt 0) { return $false }
    $subjects = @(git -C $Repo log --no-merges --format=%s "$Old..$New")
    foreach ($s in $subjects) {
        if ($s -notmatch '^Move the engine to Meitou v?\d') { return $false }
    }
    return $true
}

# Puts the repo on its integration branch (beta, else fork, else origin's default). Returns an error text, or $null.
function Switch-KenshiIntegrationBranch([string]$Repo) {
    git -C $Repo fetch -q origin
    if ($LASTEXITCODE -ne 0) { return 'fetch failed' }
    $target = $null
    foreach ($candidate in 'beta', 'fork') {
        git -C $Repo rev-parse -q --verify "refs/remotes/origin/$candidate" 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $target = $candidate; break }
    }
    if (-not $target) {
        $head = git -C $Repo symbolic-ref -q --short refs/remotes/origin/HEAD 2>$null
        if ($head) { $target = $head -replace '^origin/', '' }
    }
    if (-not $target) { return 'no beta, fork or default branch on origin' }

    $current = git -C $Repo branch --show-current
    if ($current -ne $target) {
        $dirty = @(git -C $Repo status --porcelain --untracked-files=no)
        if ($dirty.Count -gt 0) { return "uncommitted changes on '$current', not switched to $target" }
        Write-Host "  switching from '$(if ($current) { $current } else { 'detached HEAD' })' to $target"
        git -C $Repo switch -q $target 2>&1 | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
        if ($LASTEXITCODE -ne 0) { return "could not switch to $target (checked out in another worktree?)" }
    }
    git -C $Repo rev-parse --abbrev-ref '@{u}' 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { git -C $Repo branch -q --set-upstream-to "origin/$target" 2>$null }
    return $null
}

# Two thirds of the logical processors, at least one.
function Get-KenshiDefaultBuildThreads([int]$Processors = [Environment]::ProcessorCount) {
    return [Math]::Max(1, [int][Math]::Floor($Processors * 2 / 3))
}

# MSBuild nodes for a throttled build: half its processors, at least one.
function Get-KenshiBuildNodes([int]$Threads) {
    return [Math]::Max(1, [int][Math]::Floor($Threads / 2))
}

# dotnet build, throttled unless -FullSpeed. Child processes inherit this process's affinity and priority, so the
# limits are set on PowerShell itself for the build's duration and put back afterwards.
function Invoke-KenshiBuild([string]$Target, [bool]$FullSpeed, [int]$Threads) {
    if ($FullSpeed) {
        dotnet build $Target -nologo -v minimal | Out-Host
        return $LASTEXITCODE
    }
    $self = [System.Diagnostics.Process]::GetCurrentProcess()
    $oldAffinity = $self.ProcessorAffinity
    $oldPriority = $self.PriorityClass
    $count = [Math]::Max(1, [Math]::Min($Threads, [Environment]::ProcessorCount))
    try {
        $self.ProcessorAffinity = [IntPtr]([long]([Math]::Pow(2, $count) - 1))
        $self.PriorityClass = 'BelowNormal'
        dotnet build $Target -nologo -v minimal "-m:$(Get-KenshiBuildNodes $count)" -nodeReuse:false -p:UseSharedCompilation=false | Out-Host
        return $LASTEXITCODE
    } finally {
        $self.ProcessorAffinity = $oldAffinity
        $self.PriorityClass = $oldPriority
    }
}

# A test copy of the game: its folder holds a meitou-test-copy marker beside the exe.
function Test-KenshiTestCopy([string]$ExePath) {
    if (-not $ExePath) { return $false }
    return Test-Path (Join-Path (Split-Path $ExePath -Parent) 'meitou-test-copy')
}

# The running games that may lock the installed mods: every MeitouClient process but test copies.
function Get-KenshiPlayerGames($Processes = @(Get-Process MeitouClient -ErrorAction SilentlyContinue)) {
    return @($Processes | Where-Object { $_ -and -not (Test-KenshiTestCopy $_.Path) })
}

# True while another process holds the file open.
function Test-KenshiFileLocked([string]$Path) {
    if (-not (Test-Path $Path)) { return $false }
    try {
        $stream = [System.IO.File]::Open($Path, 'Open', 'ReadWrite', 'None')
        $stream.Close()
        return $false
    }
    catch [System.IO.IOException] {
        return $true
    }
}

# Copies each built mod (a folder with meitou.json and <mod>.csproj) into Kenshi\mods. Returns the mods left out because a
# running process holds their installed DLL.
function Install-KenshiModBuild([string]$Repo) {
    $locked = @()
    $kenshi = $env:KENSHI_PATH
    if (-not $kenshi) { $kenshi = 'C:\Program Files (x86)\Steam\steamapps\common\Kenshi' }
    $modsDir = Join-Path $kenshi 'mods'
    foreach ($dir in Get-ChildItem -Directory -Path $Repo) {
        $mod = $dir.Name
        if (-not (Test-Path (Join-Path $dir.FullName 'meitou.json'))) { continue }
        if (-not (Test-Path (Join-Path $dir.FullName "$mod.csproj"))) { continue }
        $release = Join-Path $dir.FullName 'bin\Release'
        $tfm = (Get-ChildItem -Directory -Path $release -ErrorAction SilentlyContinue | Select-Object -First 1).Name
        if (-not $tfm) { Write-Host "    $mod`: no Release build under $release" -ForegroundColor Yellow; continue }
        $out = Join-Path $release $tfm
        $built = Join-Path $out "$mod.dll"
        if (-not (Test-Path $built)) { Write-Host "    $mod`: no Release build at $out" -ForegroundColor Yellow; continue }
        $dest = Join-Path $modsDir $mod
        $installed = Join-Path $dest "$mod.dll"
        if ((Test-Path $installed) -and (Get-FileHash $built).Hash -eq (Get-FileHash $installed).Hash) {
            Write-Host "    $mod`: installed build is current" -ForegroundColor Green
            continue
        }
        if (Test-KenshiFileLocked $installed) {
            Write-Host "    $mod`: $installed is in use by a running game or test, not installed" -ForegroundColor Yellow
            $locked += $mod
            continue
        }
        New-Item -ItemType Directory -Force $dest | Out-Null
        Copy-Item (Join-Path $out '*.dll'), (Join-Path $out '*.pdb') $dest -Force
        Copy-Item (Join-Path $dir.FullName 'meitou.json') $dest -Force
        if ((Test-Path $installed) -and (Get-FileHash $built).Hash -eq (Get-FileHash $installed).Hash) {
            Write-Host "    $mod`: was out of date, reinstalled" -ForegroundColor Cyan
        } else {
            Write-Host "    $mod`: could not install to $dest" -ForegroundColor Red
        }
    }
    return $locked
}

function Update-KenshiMod {
    param(
        [string]$Root = (Join-Path $env:USERPROFILE 'source\repos'),
        [string[]]$Owner,
        [switch]$Force,
        [switch]$FullSpeed,
        [int]$BuildThreads = (Get-KenshiDefaultBuildThreads),
        [int]$CooldownSeconds = 10
    )
    $game = Get-KenshiPlayerGames
    if ($game.Count -gt 0) {
        Write-Host "Close Meitou first (process $($game.Id -join ', ')): a running game locks the mod files." -ForegroundColor Yellow
        return
    }

    $owners = Get-KenshiModOwners $Owner
    $repos = @()
    foreach ($dir in Get-ChildItem -Directory -Path $Root | Sort-Object Name) {
        if (-not (Test-Path (Join-Path $dir.FullName '.git'))) { continue }
        $url = git -C $dir.FullName remote get-url origin 2>$null
        if ((Test-KenshiModRepoUrl $url $owners) -or (Test-KenshiModRepoFolder $dir.FullName)) { $repos += $dir }
    }
    Write-Host "$($repos.Count) Kenshi mod repos under $Root" -ForegroundColor Cyan

    # Fork engine mode is one user setting for every repo: refresh it once, from the first repo that has the script.
    $fork = $repos | ForEach-Object { Join-Path $_.FullName 'tools\Use-ForkEngine.ps1' } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($fork) { & $fork }

    $summary = @()
    foreach ($repo in $repos) {
        $path = $repo.FullName
        $name = $repo.Name
        Write-Host ""
        Write-Host "== $name" -ForegroundColor Cyan
        $problem = Switch-KenshiIntegrationBranch $path
        if ($problem) { $summary += "$name`: skipped, $problem"; Write-Host "  $problem, skipped" -ForegroundColor Yellow; continue }
        $branch = git -C $path branch --show-current
        Write-Host "  on $branch"

        if (-not $branch) { $summary += "$name`: detached HEAD, skipped"; Write-Host "  detached HEAD, skipped" -ForegroundColor Yellow; continue }
        git -C $path rev-parse --abbrev-ref '@{u}' 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) { $summary += "$name`: no upstream for $branch, skipped"; Write-Host "  $branch has no upstream branch, skipped" -ForegroundColor Yellow; continue }

        $old = git -C $path rev-parse HEAD
        git -C $path pull --ff-only
        if ($LASTEXITCODE -ne 0) { $summary += "$name`: pull failed"; Write-Host "  pull failed" -ForegroundColor Red; continue }
        $new = git -C $path rev-parse HEAD

        if ($old -eq $new -and -not $Force) { $summary += "$name`: up to date"; continue }
        if (-not $Force -and (Test-KenshiEngineMovesOnly $path $old $new)) {
            $summary += "$name`: engine moves only, not built"
            Write-Host "  engine moves only, not built" -ForegroundColor DarkGray
            continue
        }

        if (Test-Path (Join-Path $path '.gitmodules')) { git -C $path submodule update --init --recursive }

        $targets = @(Get-ChildItem -Path $path -File | Where-Object { $_.Extension -in '.sln', '.slnx', '.csproj' })
        if ($targets.Count -eq 0) { $summary += "$name`: changed, nothing to build at the top"; Write-Host "  no solution or project at the top, not built" -ForegroundColor Yellow; continue }
        $target = ($targets | Sort-Object { @('.slnx', '.sln', '.csproj').IndexOf($_.Extension) } | Select-Object -First 1).FullName

        $code = Invoke-KenshiBuild $target $FullSpeed.IsPresent $BuildThreads
        if (-not $FullSpeed -and $CooldownSeconds -gt 0) { Start-Sleep -Seconds $CooldownSeconds }
        if ($code -ne 0) { $summary += "$name`: BUILD FAILED"; Write-Host "  build failed: nothing new is installed" -ForegroundColor Red; continue }
        $locked = @(Install-KenshiModBuild $path)
        if ($locked.Count -gt 0) { $summary += "$name`: built, $($locked -join ', ') skipped: in use by a running game or test"; continue }
        $summary += "$name`: built"
    }

    Write-Host ""
    Write-Host "Summary" -ForegroundColor Cyan
    foreach ($line in $summary) {
        $color = 'Gray'
        if ($line -match ': built$') { $color = 'Green' }
        if ($line -match 'FAILED|failed') { $color = 'Red' }
        if ($line -match 'skipped') { $color = 'Yellow' }
        Write-Host "  $line" -ForegroundColor $color
    }
}
