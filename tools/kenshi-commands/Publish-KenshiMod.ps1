# Publish-KenshiMod: promotes beta -> main -> release in every Kenshi mod repo that the Workshop Watcher publishes, when beta holds
# something no production release has. The Workshop Watcher's config.json is the list: add a repo there and this command picks it up.
# Repos not on the Workshop (yet) are added with -Repo, else $env:KENSHI_PUBLISH_REPOS (owner/name, comma separated).
#
#   Publish-KenshiMod              promote every repo that has news (both steps)
#   Publish-KenshiMod -DryRun      say what it would do, changing nothing
#   Publish-KenshiMod -Stage Main  stop after beta -> main
#   Publish-KenshiMod -Only Storage,KenZzz
#   Publish-KenshiMod -Repo Meitou-Modding-Ecosystem/RTWExtensions   this repo too, though the Workshop Watcher doesn't list it
#
# Per repo:
#   1. Every repo in the Workshop Watcher's config.json, and every -Repo. Uses your clone under -Root when there is one (matched by GitHub name, so renamed
#      repos match), else a cached clone in %LOCALAPPDATA%\KenshiPublish. Repos without beta, main and release are skipped.
#   2. Compare beta with the newest production release (non-prerelease GitHub release). Changes only to the engine submodule don't
#      count (the release zip doesn't carry the engine). Nothing else changed: skip.
#   3. A push to release publishes only mods whose meitou.json version has no <id>-v<version> tag yet. If every mod is at a released
#      version, the promotion would publish nothing: skip and name the mods that need a version bump (and What's new entry).
#   4. Build promote/beta-<stamp> in a temporary worktree: beta with main and release merged in, so main ends up containing release
#      and the main -> release PR is up to date (release's "Release readiness" check is strict). Push it, PR into main.
#   5. Wait for the required checks (every check the base branch's rulesets name must have reported and passed), then merge. A repo
#      whose main and release need no approval (no CODEOWNERS on release) merges as is; where one is needed and you can't approve
#      your own PR, it merges with your bypass (--admin) if you have one (the org's release-debugger team), else the PR stays open
#      for a reviewer. CI is never bypassed: a red or missing check stops that repo.
#      When beta is already in main (an earlier run stopped at main -> release), steps 4 and 5 are skipped.
#   6. PR main -> release, wait for its checks (Release readiness included), merge with the bypass. release.yml then tags and publishes;
#      the Workshop Watcher uploads at its next run (or run Update-SteamWorkshop now).

$script:KenshiWatcherConfig = Join-Path $env:LOCALAPPDATA 'WorkshopWatcher\config.json'

function Get-KenshiRepoName([string]$Url) {
    # owner/name as GitHub has it now (follows renames, e.g. MeitouMods -> RivalryCore).
    $name = gh repo view $Url --json nameWithOwner -q .nameWithOwner 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    return $name
}

# The repos to promote: the Workshop Watcher config's (its JSON, or empty when there is none) and the extra ones, -Repo or else
# $env:KENSHI_PUBLISH_REPOS (comma separated). Each once, as owner/name.
function Get-KenshiPublishRepos([string]$ConfigJson, [string[]]$Repo) {
    $watched = @()
    if ($ConfigJson) { $watched = @(($ConfigJson | ConvertFrom-Json).items | ForEach-Object { $_.repo }) }
    $extra = @($Repo)
    if (-not $Repo -and $env:KENSHI_PUBLISH_REPOS) { $extra = @($env:KENSHI_PUBLISH_REPOS -split ',') }
    $all = @($watched) + @($extra | ForEach-Object { "$_".Trim() }) | Where-Object { $_ -match '^[^/\s]+/[^/\s]+$' }
    return @($all | Sort-Object -Unique)
}

# True for a clone that holds a mod: a meitou.json at its top or one folder down.
function Test-KenshiModClone([string]$Path) {
    if (Test-Path (Join-Path $Path 'meitou.json')) { return $true }
    return @(Get-ChildItem -Path $Path -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName 'meitou.json') }).Count -gt 0
}

function Get-KenshiModTag([string]$Id, [string]$Version) { return (($Id -replace '\.', '-') + '-v' + $Version) }

# The check names a branch's rulesets require, from the JSON of GET repos/<repo>/rules/branches/<branch>.
function Get-KenshiRequiredCheckNames([string]$RulesJson) {
    if (-not $RulesJson) { return @() }
    $rules = @($RulesJson | ConvertFrom-Json)
    $checks = $rules | Where-Object { $_.type -eq 'required_status_checks' } | ForEach-Object { $_.parameters.required_status_checks }
    return @($checks | ForEach-Object { $_.context } | Sort-Object -Unique)
}

# The required names not yet among the PR's reported checks.
function Get-KenshiMissingChecks([string[]]$Required, [string[]]$Reported) {
    return @($Required | Where-Object { $_ -and $Reported -notcontains $_ })
}

# Waits for a PR's required checks. Returns $true when they all passed. gh pr checks --required passes while a check the
# base requires has not been created yet (release's Release readiness starts after the others), so every check the base
# branch's rulesets name must also have reported.
function Wait-KenshiPrChecks([string]$Repo, [int]$Number, [string]$Base) {
    $required = @(Get-KenshiRequiredCheckNames (gh api "repos/$Repo/rules/branches/$Base" 2>$null | Out-String))
    $deadline = (Get-Date).AddMinutes(90)
    while ((Get-Date) -lt $deadline) {
        $out = gh pr checks $Number -R $Repo --required 2>&1 | Out-String
        $code = $LASTEXITCODE
        if ($code -ne 0 -and $code -ne 8 -and $out -notmatch 'no (required )?checks reported') {
            Write-Host $out.TrimEnd() -ForegroundColor Red
            return $false
        }
        if ($code -eq 0) {
            $reported = @(gh pr checks $Number -R $Repo --json name -q '.[].name' 2>$null)
            $missing = Get-KenshiMissingChecks $required $reported
            if ($missing.Count -eq 0) { return $true }
            Write-Host "    waiting for $($missing -join ', ') to start"
        }
        Start-Sleep -Seconds 30
    }
    Write-Host "    checks still pending after 90 minutes" -ForegroundColor Red
    return $false
}

# Finds or opens a PR from head into base; returns its number, or 0.
# The PR number from gh pr create's output, or 0. gh 2.105 prints a "gh event listen" hint after the URL, so the
# number is read from the /pull/<n> URL rather than the last line.
function Get-KenshiPrNumber([string]$Output) {
    if ($Output -match '/pull/(\d+)') { return [int]$Matches[1] }
    return 0
}

function Open-KenshiPr([string]$Repo, [string]$Head, [string]$Base, [string]$Title) {
    $existing = gh pr list -R $Repo --base $Base --head $Head --state open --json number -q '.[0].number'
    if ($existing) { Write-Host "    reusing open PR #$existing ($Head -> $Base)"; return [int]$existing }
    $body = "Promotion opened by Publish-KenshiMod. The commit list below is filled in by the promotion-description workflow."
    $url = gh pr create -R $Repo --base $Base --head $Head --title $Title --body $body 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Write-Host "    could not open the PR: $url" -ForegroundColor Red; return 0 }
    $number = Get-KenshiPrNumber $url
    if (-not $number) { Write-Host "    opened a PR but found no PR URL in gh's output: $url" -ForegroundColor Red; return 0 }
    Write-Host "    opened PR #$number ($Head -> $Base)"
    return $number
}

# True when origin/main already holds every commit of origin/beta (nothing left for beta -> main).
function Test-KenshiBetaInMain([string]$Path) {
    git -C $Path merge-base --is-ancestor origin/beta origin/main 2>$null
    return $LASTEXITCODE -eq 0
}

function Merge-KenshiPr([string]$Repo, [int]$Number, [string]$Base) {
    Write-Host "    waiting for required checks on #$Number ..."
    if (-not (Wait-KenshiPrChecks $Repo $Number $Base)) { Write-Host "    #$Number left open: checks did not pass" -ForegroundColor Red; return $false }
    gh pr merge $Number -R $Repo --merge 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        # Refused for a missing approval: an owner with a bypass merges past it; anyone else waits for a reviewer.
        gh pr merge $Number -R $Repo --merge --admin | Out-Null
    }
    if ($LASTEXITCODE -ne 0) { Write-Host "    #$Number could not be merged (it may need another writer's approval)" -ForegroundColor Red; return $false }
    Write-Host "    merged #$Number" -ForegroundColor Green
    return $true
}

function Publish-KenshiMod {
    param(
        [string]$Root = (Join-Path $env:USERPROFILE 'source\repos'),
        [ValidateSet('Main', 'Release')][string]$Stage = 'Release',
        [string[]]$Only,
        [string[]]$Repo,
        [switch]$DryRun
    )
    $config = $null
    if (Test-Path $script:KenshiWatcherConfig) { $config = Get-Content $script:KenshiWatcherConfig -Raw }
    $watched = Get-KenshiPublishRepos $config $Repo
    if ($watched.Count -eq 0) {
        Write-Host "No repos: no Workshop Watcher config at $script:KenshiWatcherConfig, and no -Repo or KENSHI_PUBLISH_REPOS" -ForegroundColor Red
        return
    }

    # One clone per watched GitHub repo: yours under -Root (prefer one checked out on beta), else a cached one.
    $clones = [ordered]@{}
    foreach ($name in $watched) {
        if ($Only -and ($Only -notcontains $name.Split('/')[1])) { continue }
        $clones[$name] = $null
    }
    $leftOut = @()
    foreach ($dir in Get-ChildItem -Directory -Path $Root | Sort-Object Name) {
        if (-not (Test-Path (Join-Path $dir.FullName '.git'))) { continue }
        $url = git -C $dir.FullName remote get-url origin 2>$null
        if (-not $url -or $url -notmatch 'github\.com') { continue }
        $hit = $clones.Keys | Where-Object { $url -match ('(?i)github\.com[/:]' + [regex]::Escape($_) + '(\.git)?/?$') } | Select-Object -First 1
        if (-not $hit) {
            # Renamed repo (origin still has the old name), or a mod repo left out: ask GitHub only for URLs in a listed owner.
            $owner = ($url -replace '(?i)^.*github\.com[/:]([^/]+)/.*$', '$1')
            if (-not ($watched | Where-Object { $_ -like "$owner/*" })) { continue }
            $resolved = Get-KenshiRepoName $url
            if ($resolved -and $clones.Contains($resolved)) { $hit = $resolved }
            elseif ($resolved -and -not $Only -and $watched -notcontains $resolved -and (Test-KenshiModClone $dir.FullName)) { $leftOut += $resolved }
        }
        if (-not $hit) { continue }
        $onBeta = (git -C $dir.FullName branch --show-current) -eq 'beta'
        if (-not $clones[$hit] -or $onBeta) { $clones[$hit] = $dir.FullName }
    }
    $cache = Join-Path $env:LOCALAPPDATA 'KenshiPublish'
    foreach ($name in @($clones.Keys)) {
        if ($clones[$name]) { continue }
        $dest = Join-Path $cache ($name -replace '/', '_')
        if (-not (Test-Path (Join-Path $dest '.git'))) {
            Write-Host "Cloning $name (no local clone) into $dest"
            git clone -q --filter=blob:none --no-checkout "https://github.com/$name.git" $dest
            if ($LASTEXITCODE -ne 0) { Write-Host "  could not clone $name" -ForegroundColor Red; continue }
        }
        $clones[$name] = $dest
    }
    Write-Host "$($clones.Count) repos$(if ($DryRun) { ' (dry run)' })" -ForegroundColor Cyan
    foreach ($name in @($leftOut | Sort-Object -Unique)) {
        Write-Host "  left out: $name (not in the Workshop Watcher's list; add it with -Repo or KENSHI_PUBLISH_REPOS)" -ForegroundColor Yellow
    }

    $summary = @()
    foreach ($target in @($clones.Keys | Sort-Object)) {
        $path = $clones[$target]
        Write-Host ""
        Write-Host "== $target" -ForegroundColor Cyan
        if (-not $path) { $summary += "$target`: no clone"; continue }
        $heads = @(git -C $path ls-remote --heads origin beta main release | ForEach-Object { ($_ -split 'refs/heads/')[1] })
        if ($heads.Count -lt 3) {
            $summary += "$target`: skipped, no beta/main/release (has: $($heads -join ', '))"
            Write-Host "  no beta, main and release branches: skipped" -ForegroundColor DarkGray
            continue
        }
        # No --tags: the rolling <slug>-beta prerelease tags move on every beta build and would be refused as clobbering.
        git -C $path fetch -q origin beta main release
        if ($LASTEXITCODE -ne 0) { $summary += "$target`: fetch failed"; continue }

        # 2. News since the newest production release?
        $latest = gh release list -R $target --exclude-pre-releases --limit 1 --json tagName -q '.[0].tagName'
        $changed = @()
        if ($latest) {
            git -C $path fetch -q origin "+refs/tags/$latest`:refs/tags/$latest" 2>$null
            $changed = @(git -C $path diff --name-only "$latest" origin/beta | Where-Object { $_ -ne 'engine' })
            if ($changed.Count -eq 0) {
                $summary += "$target`: nothing new since $latest"
                Write-Host "  nothing but engine moves since $latest" -ForegroundColor DarkGray
                continue
            }
        }
        Write-Host "  $($changed.Count) files changed since $(if ($latest) { $latest } else { 'the start (no release yet)' })"

        # 3. Would the release publish anything?
        $tags = @(gh release list -R $target --exclude-pre-releases --limit 500 --json tagName -q '.[].tagName')
        $fresh = @(); $stale = @(); $released = @()
        foreach ($manifest in git -C $path ls-tree -r --name-only origin/beta | Where-Object { $_ -match '(^|/)meitou\.json$' }) {
            $m = git -C $path show "origin/beta:$manifest" | ConvertFrom-Json
            $tag = Get-KenshiModTag $m.id $m.version
            if ($tags -contains $tag) { $released += "$($m.id) $($m.version)" }
            $folder = Split-Path $manifest -Parent
            if ($tags -notcontains $tag) { $fresh += $tag }
            elseif (-not $folder -or @($changed | Where-Object { $_ -like "$folder/*" }).Count -gt 0) { $stale += $tag }
        }
        if ($fresh.Count -eq 0) {
            $summary += "$target`: changes but no version bump ($($released -join ', ') already released)"
            Write-Host "  nothing to publish: $($released -join ', ') already released (the version in meitou.json already has a release tag)" -ForegroundColor Yellow
            Write-Host "  only if players get something new: raise the version in meitou.json in a PR into beta, then run this again" -ForegroundColor Yellow
            continue
        }
        Write-Host "  will publish: $($fresh -join ', ')"
        if ($stale.Count -gt 0) { Write-Host "  changed but not bumped (won't publish): $($stale -join ', ')" -ForegroundColor Yellow }
        if ($DryRun) { $summary += "$target`: would promote ($($fresh -join ', '))"; continue }

        # A run that stopped at main -> release already put all of beta into main: carry on from step 6 instead of opening an empty PR.
        if (Test-KenshiBetaInMain $path) {
            Write-Host "  beta is already in main: continuing at main -> release"
            if ($Stage -eq 'Main') { $summary += "$target`: already on main"; continue }
            $toRelease = Open-KenshiPr $target 'main' 'release' "Release $($fresh -join ', ')"
            if (-not $toRelease -or -not (Merge-KenshiPr $target $toRelease 'release')) { $summary += "$target`: on main, stopped at main -> release (#$toRelease)"; continue }
            $summary += "$target`: released $($fresh -join ', ') (#$toRelease)"
            continue
        }

        # 4. Promotion branch: beta + main + release.
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $branch = "promote/beta-$stamp"
        $work = Join-Path ([IO.Path]::GetTempPath()) "kenshi-promote-$($target.Split('/')[1])-$stamp"
        git -C $path worktree add -q --detach $work origin/beta
        $ok = $LASTEXITCODE -eq 0
        if ($ok) {
            git -C $work merge -q --no-edit origin/main origin/release -m "Merge main and release into the promotion of beta"
            if ($LASTEXITCODE -ne 0) { git -C $work merge --abort 2>$null; $ok = $false; Write-Host "  main/release don't merge cleanly into beta" -ForegroundColor Red }
        }
        if ($ok) { git -C $work push -q origin "HEAD:refs/heads/$branch"; $ok = $LASTEXITCODE -eq 0 }
        git -C $path worktree remove --force $work 2>$null
        if (-not $ok) { $summary += "$target`: could not build the promotion branch"; continue }

        # 5. beta -> main.
        $toMain = Open-KenshiPr $target $branch 'main' 'Promote beta to main'
        if (-not $toMain -or -not (Merge-KenshiPr $target $toMain 'main')) { $summary += "$target`: stopped at beta -> main (#$toMain)"; continue }
        git -C $path push -q origin --delete $branch 2>$null
        if ($Stage -eq 'Main') { $summary += "$target`: promoted to main (#$toMain)"; continue }

        # 6. main -> release.
        $toRelease = Open-KenshiPr $target 'main' 'release' "Release $($fresh -join ', ')"
        if (-not $toRelease -or -not (Merge-KenshiPr $target $toRelease 'release')) { $summary += "$target`: on main (#$toMain), stopped at main -> release (#$toRelease)"; continue }
        $summary += "$target`: released $($fresh -join ', ') (#$toMain, #$toRelease)"
    }

    Write-Host ""
    Write-Host "Summary" -ForegroundColor Cyan
    foreach ($line in $summary) {
        $color = 'Gray'
        if ($line -match ': released|would promote|promoted to main') { $color = 'Green' }
        if ($line -match 'stopped|failed|could not') { $color = 'Red' }
        if ($line -match 'no version bump') { $color = 'Yellow' }
        Write-Host "  $line" -ForegroundColor $color
    }
}
