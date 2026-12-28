BeforeAll {
    $script:Dir = Join-Path $PSScriptRoot '..\..\tools\kenshi-commands'
    foreach ($name in 'Publish-KenshiMod', 'Update-KenshiMod', 'Start-Kenshi') { . (Join-Path $script:Dir "$name.ps1") }
}

Describe 'scripts' {
    It '<name> parses and defines its command' -ForEach @(
        @{ name = 'Publish-KenshiMod' }
        @{ name = 'Update-KenshiMod' }
        @{ name = 'Start-Kenshi' }
    ) {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Dir "$name.ps1"), [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
        Get-Command $name -CommandType Function | Should -Not -BeNullOrEmpty
    }

    It 'names no user folder or credential' {
        # The repository is public: paths come from $env:USERPROFILE and tokens from the gh login.
        $text = Get-ChildItem $script:Dir -Filter *.ps1 | ForEach-Object { Get-Content $_.FullName -Raw }
        $text -join "`n" | Should -Not -Match '(?i)[a-z]:\\Users\\[^\\$]'
        $text -join "`n" | Should -Not -Match '(ghp_|gho_|github_pat_)[A-Za-z0-9_]{20,}'
    }
}

Describe 'Publish-KenshiMod' {
    It 'tags <id> <version> as <tag>' -ForEach @(
        @{ id = 'bathhouse'; version = '0.3.0'; tag = 'bathhouse-v0.3.0' }
        @{ id = 'work.bars'; version = '1.2.3'; tag = 'work-bars-v1.2.3' }
    ) {
        Get-KenshiModTag $id $version | Should -Be $tag
    }

    It 'reads the PR number when gh prints a hint after the URL' {
        $output = "https://github.com/Meitou-Modding-Ecosystem/Bathhouse/pull/290`nTip: run gh event listen to follow this pull request"
        Get-KenshiPrNumber $output | Should -Be 290
    }

    It 'reads 0 when gh printed no PR URL' {
        Get-KenshiPrNumber 'pull request create failed' | Should -Be 0
    }

    It 'reads the check names the rulesets require' {
        $json = '[{"type":"pull_request"},{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"Development readiness"},{"context":"Release readiness"}]}}]'
        Get-KenshiRequiredCheckNames $json | Should -Be @('Development readiness', 'Release readiness')
    }

    It 'requires no check when the branch has no rules' {
        Get-KenshiRequiredCheckNames '[]' | Should -BeNullOrEmpty
        Get-KenshiRequiredCheckNames '' | Should -BeNullOrEmpty
    }

    It 'waits for a required check that has not started' {
        $missing = Get-KenshiMissingChecks @('Development readiness', 'Release readiness') @('Development readiness', 'build / build')
        $missing | Should -Be @('Release readiness')
    }

    It 'misses nothing once every required check reported' {
        Get-KenshiMissingChecks @('Release readiness') @('Release readiness', 'describe / describe') | Should -BeNullOrEmpty
    }
}

Describe 'Test-KenshiBetaInMain' {
    BeforeAll {
        $script:Repo = Join-Path ([IO.Path]::GetTempPath()) ("kenshi-beta-in-main-" + [guid]::NewGuid())
        git init -q $script:Repo
        git -C $script:Repo -c user.name=t -c user.email=t@t commit -q --allow-empty -m one
        git -C $script:Repo update-ref refs/remotes/origin/main HEAD
        git -C $script:Repo -c user.name=t -c user.email=t@t commit -q --allow-empty -m two
        git -C $script:Repo update-ref refs/remotes/origin/beta HEAD
    }
    AfterAll { Remove-Item -Recurse -Force $script:Repo }

    It 'is false while beta has commits main lacks' {
        Test-KenshiBetaInMain $script:Repo | Should -BeFalse
    }

    It 'is true once main holds beta' {
        git -C $script:Repo update-ref refs/remotes/origin/main refs/remotes/origin/beta
        Test-KenshiBetaInMain $script:Repo | Should -BeTrue
    }
}

Describe 'Update-KenshiMod' {
    It 'counts <url> as <expected>' -ForEach @(
        @{ url = 'https://github.com/Meitou-Modding-Ecosystem/Bathhouse.git'; expected = $true }
        @{ url = 'git@github.com:meitou-modding-ecosystem/storage'; expected = $true }
        @{ url = 'https://github.com/TheIvoryDisaster/GutenStructure'; expected = $true }
        @{ url = 'https://github.com/VlcekM/MeitouClient'; expected = $false }
        @{ url = ''; expected = $false }
    ) {
        Test-KenshiModRepoUrl $url | Should -Be $expected
    }
}

Describe 'Update-KenshiMod build throttle' {
    It 'uses <threads> of <processors> processors by default' -ForEach @(
        @{ processors = 24; threads = 16 }
        @{ processors = 12; threads = 8 }
        @{ processors = 1; threads = 1 }
    ) {
        Get-KenshiDefaultBuildThreads $processors | Should -Be $threads
    }

    It 'builds <nodes> projects at once on <threads> processors' -ForEach @(
        @{ threads = 16; nodes = 8 }
        @{ threads = 8; nodes = 4 }
        @{ threads = 1; nodes = 1 }
    ) {
        Get-KenshiBuildNodes $threads | Should -Be $nodes
    }
}

Describe 'Test-KenshiEngineMovesOnly' {
    BeforeAll {
        $script:Repo = Join-Path ([IO.Path]::GetTempPath()) ("kenshi-engine-moves-" + [guid]::NewGuid())
        git init -q $script:Repo
        function script:Commit([string]$File, [string]$Subject) {
            Set-Content (Join-Path $script:Repo $File) ([guid]::NewGuid())
            git -C $script:Repo add -A
            git -C $script:Repo -c user.name=t -c user.email=t@t commit -q -m $Subject
            return (git -C $script:Repo rev-parse HEAD)
        }
        $script:Start = Commit 'README.md' 'Start'
        $script:Nightly = Commit 'engine' 'Move the engine to Meitou v0.30.3-nightly.20261215'
        $script:Release = Commit 'engine' 'Move the engine to Meitou v0.38.1'
        $script:ByHand = Commit 'engine' 'Point the engine at a fork commit'
        $script:Code = Commit 'Mod.cs' 'Change the mod'
    }
    AfterAll { Remove-Item -Recurse -Force $script:Repo }

    It 'skips nightly and release engine moves' {
        Test-KenshiEngineMovesOnly $script:Repo $script:Start $script:Release | Should -BeTrue
    }

    It 'builds an engine change that is not a bot move' {
        Test-KenshiEngineMovesOnly $script:Repo $script:Release $script:ByHand | Should -BeFalse
    }

    It 'builds when any other file changed' {
        Test-KenshiEngineMovesOnly $script:Repo $script:ByHand $script:Code | Should -BeFalse
    }
}

Describe 'Start-Kenshi' {
    It 'quotes arguments with spaces or quotes' {
        ConvertTo-KenshiCommandLine @('--load', 'C:\saves\Phoenix Glaives', '--x', 'a"b') | Should -Be '--load "C:\saves\Phoenix Glaives" --x "a\"b"'
    }
}
