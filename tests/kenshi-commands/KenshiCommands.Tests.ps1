BeforeAll {
    $script:Dir = Join-Path $PSScriptRoot '..\..\tools\kenshi-commands'
    foreach ($name in 'Publish-KenshiMod', 'Update-KenshiMod', 'Update-SteamWorkshop', 'Start-Kenshi', 'Install-KenshiCommands') {
        . (Join-Path $script:Dir "$name.ps1")
    }
}

Describe 'scripts' {
    It '<name> parses and defines its command' -ForEach @(
        @{ name = 'Publish-KenshiMod' }
        @{ name = 'Update-KenshiMod' }
        @{ name = 'Update-SteamWorkshop' }
        @{ name = 'Start-Kenshi' }
        @{ name = 'Install-KenshiCommands' }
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

    It 'adds -Repo to the Workshop Watcher list' {
        $config = '{"items":[{"repo":"Meitou-Modding-Ecosystem/Storage"},{"repo":"Meitou-Modding-Ecosystem/Storage"}]}'
        $repos = Get-KenshiPublishRepos $config @('Meitou-Modding-Ecosystem/RTWExtensions', ' Meitou-Modding-Ecosystem/Storage ')
        $repos | Should -Be @('Meitou-Modding-Ecosystem/RTWExtensions', 'Meitou-Modding-Ecosystem/Storage')
    }

    It 'reads KENSHI_PUBLISH_REPOS when there is no -Repo, with or without a Workshop Watcher config' {
        $saved = $env:KENSHI_PUBLISH_REPOS
        try {
            $env:KENSHI_PUBLISH_REPOS = ' Meitou-Modding-Ecosystem/RepopulateTheWasteland , Meitou-Modding-Ecosystem/RTWExtensions,'
            $both = @('Meitou-Modding-Ecosystem/RepopulateTheWasteland', 'Meitou-Modding-Ecosystem/RTWExtensions')
            Get-KenshiPublishRepos $null $null | Should -Be $both
            Get-KenshiPublishRepos '{"items":[]}' @('Owner/Only') | Should -Be @('Owner/Only')
        }
        finally {
            $env:KENSHI_PUBLISH_REPOS = $saved
        }
    }

    It 'knows a mod clone by its meitou.json, at the top or one folder down' {
        $top = Join-Path $TestDrive 'top'; New-Item -ItemType Directory -Path $top | Out-Null; Set-Content (Join-Path $top 'meitou.json') '{}'
        $nested = Join-Path $TestDrive 'nested'; New-Item -ItemType Directory -Path (Join-Path $nested 'Mod') -Force | Out-Null
        Set-Content (Join-Path $nested 'Mod/meitou.json') '{}'
        $plain = Join-Path $TestDrive 'plain'; New-Item -ItemType Directory -Path (Join-Path $plain 'docs') -Force | Out-Null
        Test-KenshiModClone $top | Should -BeTrue
        Test-KenshiModClone $nested | Should -BeTrue
        Test-KenshiModClone $plain | Should -BeFalse
    }

    It 'has no repos without a config, -Repo or KENSHI_PUBLISH_REPOS' {
        $saved = $env:KENSHI_PUBLISH_REPOS
        try {
            $env:KENSHI_PUBLISH_REPOS = $null
            Get-KenshiPublishRepos $null $null | Should -BeNullOrEmpty
        }
        finally {
            $env:KENSHI_PUBLISH_REPOS = $saved
        }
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
        @{ url = 'https://github.com/SomeAuthor/MyMod'; expected = $false }
        @{ url = ''; expected = $false }
    ) {
        Test-KenshiModRepoUrl $url (Get-KenshiModOwners @('Meitou-Modding-Ecosystem')) | Should -Be $expected
    }

    It 'counts every repo of the owners given' {
        Test-KenshiModRepoUrl 'https://github.com/SomeAuthor/MyMod' @('SomeAuthor') | Should -BeTrue
        Test-KenshiModRepoUrl 'https://github.com/Meitou-Modding-Ecosystem/Bathhouse' @('SomeAuthor') | Should -BeFalse
    }

    It 'reads the owners from -Owner, then KENSHI_MOD_OWNERS, then defaults to the org' {
        $saved = $env:KENSHI_MOD_OWNERS
        try {
            $env:KENSHI_MOD_OWNERS = 'A, B'
            Get-KenshiModOwners @('C') | Should -Be @('C')
            Get-KenshiModOwners | Should -Be @('A', 'B')
            $env:KENSHI_MOD_OWNERS = $null
            Get-KenshiModOwners | Should -Be @('Meitou-Modding-Ecosystem')
        } finally {
            $env:KENSHI_MOD_OWNERS = $saved
        }
    }

    Context 'any owner''s mod repo' {
        BeforeEach {
            $script:Folder = Join-Path ([IO.Path]::GetTempPath()) ("kenshi-mod-folder-" + [guid]::NewGuid())
            New-Item -ItemType Directory -Force (Join-Path $script:Folder 'engine') | Out-Null
        }
        AfterEach { Remove-Item -Recurse -Force $script:Folder }

        It 'counts a repo whose engine submodule is MeitouClient' {
            Set-Content (Join-Path $script:Folder '.gitmodules') "[submodule `"engine`"]`n`tpath = engine`n`turl = https://github.com/VlcekM/MeitouClient.git"
            Test-KenshiModRepoFolder $script:Folder | Should -BeTrue
        }

        It 'counts a repo with a mod folder' {
            New-Item -ItemType Directory (Join-Path $script:Folder 'MyMod') | Out-Null
            Set-Content (Join-Path $script:Folder 'MyMod\meitou.json') '{}'
            Test-KenshiModRepoFolder $script:Folder | Should -BeTrue
        }

        It 'skips a repo that is neither' {
            Set-Content (Join-Path $script:Folder 'engine\meitou.json') '{}'
            Set-Content (Join-Path $script:Folder '.gitmodules') "[submodule `"lib`"]`n`turl = https://github.com/someone/lib.git`n"
            Test-KenshiModRepoFolder $script:Folder | Should -BeFalse
        }
    }
}

Describe 'Update-KenshiMod running games' {
    BeforeAll {
        $script:Player = Join-Path $TestDrive 'player'
        $script:Copy = Join-Path $TestDrive 'copy'
        New-Item -ItemType Directory -Path $script:Player, $script:Copy -Force | Out-Null
        Set-Content (Join-Path $script:Copy 'meitou-test-copy') ''
    }

    It 'tells a test copy by the marker beside its exe' {
        Test-KenshiTestCopy (Join-Path $script:Copy 'MeitouClient.exe') | Should -BeTrue
        Test-KenshiTestCopy (Join-Path $script:Player 'MeitouClient.exe') | Should -BeFalse
        Test-KenshiTestCopy $null | Should -BeFalse
    }

    It 'stops only for the player''s own games' {
        $games = @(
            [pscustomobject]@{ Id = 1; Path = (Join-Path $script:Player 'MeitouClient.exe') }
            [pscustomobject]@{ Id = 2; Path = (Join-Path $script:Copy 'MeitouClient.exe') }
        )
        (Get-KenshiPlayerGames $games).Id | Should -Be @(1)
        Get-KenshiPlayerGames @($games[1]) | Should -BeNullOrEmpty
        Get-KenshiPlayerGames @() | Should -BeNullOrEmpty
    }

    It 'sees a DLL another process holds open' {
        $dll = Join-Path $TestDrive 'Mod.dll'
        Set-Content $dll 'x'
        Test-KenshiFileLocked $dll | Should -BeFalse
        $held = [System.IO.File]::Open($dll, 'Open', 'Read', 'Read')
        try { Test-KenshiFileLocked $dll | Should -BeTrue }
        finally { $held.Close() }
        Test-KenshiFileLocked (Join-Path $TestDrive 'missing.dll') | Should -BeFalse
    }
}

Describe 'Install-KenshiCommands' {
    BeforeAll { $script:Block = Get-KenshiProfileBlock 'C:\repos\GutenStructure\tools\kenshi-commands' }

    It 'loads every command from the clone' {
        foreach ($name in 'Publish-KenshiMod', 'Update-KenshiMod', 'Update-SteamWorkshop', 'Start-Kenshi') { $script:Block | Should -Match $name }
        $script:Block | Should -Match ([regex]::Escape("'C:\repos\GutenStructure\tools\kenshi-commands'"))
    }

    It 'adds the block to an empty profile and keeps other lines' {
        Set-KenshiProfileBlock '' $script:Block | Should -Be ($script:Block + "`r`n")
        $text = Set-KenshiProfileBlock "Set-Alias ll Get-ChildItem`r`n" $script:Block
        $text | Should -Match '^Set-Alias ll Get-ChildItem'
        $text | Should -Match ([regex]::Escape($script:Block))
    }

    It 'replaces its own block instead of adding a second' {
        $other = Get-KenshiProfileBlock 'D:\GS\tools\kenshi-commands'
        $text = Set-KenshiProfileBlock (Set-KenshiProfileBlock "Set-Alias ll Get-ChildItem" $script:Block) $other
        ([regex]::Matches($text, 'Kenshi commands \(')).Count | Should -Be 1
        $text | Should -Match ([regex]::Escape("'D:\GS\tools\kenshi-commands'"))
        $text | Should -Match 'Set-Alias ll'
    }

    It 'takes the block out again' {
        Set-KenshiProfileBlock (Set-KenshiProfileBlock "Set-Alias ll Get-ChildItem" $script:Block) '' | Should -Be "Set-Alias ll Get-ChildItem`r`n"
    }

    It 'leaves a profile that already loads the commands by hand' {
        $text = "`$kenshiCommands = `"`$env:USERPROFILE\source\repos\GutenStructure\tools\kenshi-commands`"`r`n"
        Set-KenshiProfileBlock $text $script:Block | Should -Be $text
    }
}

Describe 'Update-SteamWorkshop' {
    It 'runs the watcher the installer put in LOCALAPPDATA' {
        Get-KenshiWatcherScript | Should -Be (Join-Path $env:LOCALAPPDATA 'WorkshopWatcher\WorkshopWatcher.ps1')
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
