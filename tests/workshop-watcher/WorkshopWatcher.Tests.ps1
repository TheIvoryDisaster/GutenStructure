BeforeAll {
    . (Join-Path $PSScriptRoot '..\..\tools\workshop-watcher\WorkshopWatcher.ps1')

    function New-TestRelease {
        param([long]$Id, [string]$Published, [bool]$Draft = $false, [bool]$Prerelease = $false)
        [pscustomobject]@{ id = $Id; draft = $Draft; prerelease = $Prerelease; published_at = $Published; tag_name = "v$Id" }
    }
}

Describe 'cron schedules' {
    # 2026-11-18 is a Wednesday.
    It 'runs <expression> after <after> at <expected>' -ForEach @(
        @{ expression = '0 9 * * *'; after = '2026-11-18 08:00'; expected = '2026-11-18 09:00' }
        @{ expression = '0 9 * * *'; after = '2026-11-18 09:00'; expected = '2026-11-19 09:00' }
        @{ expression = '*/30 * * * *'; after = '2026-11-18 10:05'; expected = '2026-11-18 10:30' }
        @{ expression = '0 */6 * * *'; after = '2026-11-18 13:10'; expected = '2026-11-18 18:00' }
        @{ expression = '0 12 * * SUN'; after = '2026-11-18 08:00'; expected = '2026-11-22 12:00' }
        @{ expression = '0 0 * * 7'; after = '2026-11-18 08:00'; expected = '2026-11-22 00:00' }
        @{ expression = '30 18 * * 1-5'; after = '2026-11-20 19:00'; expected = '2026-11-23 18:30' }
        @{ expression = '0 8,20 * * *'; after = '2026-11-18 08:00'; expected = '2026-11-18 20:00' }
        @{ expression = '0 0 1 * MON'; after = '2026-11-18 08:00'; expected = '2026-11-23 00:00' }
        @{ expression = '0 3 1 JAN *'; after = '2026-11-18 08:00'; expected = '2027-01-01 03:00' }
        @{ expression = '0 0 29 2 *'; after = '2026-11-18 08:00'; expected = '2028-02-29 00:00' }
        @{ expression = '@daily'; after = '2026-11-18 08:00'; expected = '2026-11-19 00:00' }
        @{ expression = '0 9-17/4 * * *'; after = '2026-11-18 09:30'; expected = '2026-11-18 13:00' }
        # A day field starting with * counts as unrestricted for the either-day rule, as in cronie: odd days that are Mondays.
        @{ expression = '0 9 */2 * 1'; after = '2026-11-18 08:00'; expected = '2026-11-23 09:00' }
        @{ expression = '0 9 1 * */2'; after = '2026-11-18 08:00'; expected = '2026-12-01 09:00' }
    ) {
        $next = Get-NextCronTime -Expression $expression -After ([datetime]$after)
        $next | Should -Be ([datetime]$expected)
    }

    It 'rejects <expression>' -ForEach @(
        @{ expression = '60 * * * *' }
        @{ expression = '* 24 * * *' }
        @{ expression = '0 9 * *' }
        @{ expression = '*/0 * * * *' }
        @{ expression = '0 9 * * FUNDAY' }
        @{ expression = '5-1 * * * *' }
    ) {
        { ConvertFrom-CronExpression -Expression $expression } | Should -Throw
    }

    It 'rejects a date that never exists' {
        { Get-NextCronTime -Expression '0 0 31 2 *' -After ([datetime]'2026-11-18') } | Should -Throw '*never matches*'
    }
}

Describe 'interval and time-of-day schedules' {
    It 'repeats every N minutes' {
        $schedule = New-WatcherSchedule -Every 90
        Get-NextRunTime -Schedule $schedule -After ([datetime]'2026-11-18 10:00') | Should -Be ([datetime]'2026-11-18 11:30')
    }

    It 'refuses intervals under the minimum' {
        { New-WatcherSchedule -Every 4 } | Should -Throw
    }

    It 'runs at the next listed time of day' {
        $schedule = New-WatcherSchedule -At '19:30, 07:30'
        $schedule.at | Should -Be '07:30,19:30'
        Get-NextRunTime -Schedule $schedule -After ([datetime]'2026-11-18 08:00') | Should -Be ([datetime]'2026-11-18 19:30')
        Get-NextRunTime -Schedule $schedule -After ([datetime]'2026-11-18 19:30') | Should -Be ([datetime]'2026-11-19 07:30')
    }

    It 'refuses a bad time of day' {
        { New-WatcherSchedule -At '25:00' } | Should -Throw
    }

    It 'needs exactly one schedule option' {
        { New-WatcherSchedule } | Should -Throw
        { New-WatcherSchedule -Every 60 -At '09:00' } | Should -Throw
    }

    It 'reads an install answer as <kind>' -ForEach @(
        @{ answer = '360'; kind = 'every' }
        @{ answer = '07:30,19:30'; kind = 'at' }
        @{ answer = '0 9 * * 1-5'; kind = 'cron' }
    ) {
        $schedule = ConvertFrom-ScheduleAnswer -Answer $answer
        @($schedule.PSObject.Properties.Name) | Should -Be @($kind)
    }
}

Describe 'release selection' {
    It 'picks the newest stable release' {
        $releases = @(
            New-TestRelease -Id 1 -Published '2026-11-01T00:00:00Z'
            New-TestRelease -Id 2 -Published '2026-11-10T00:00:00Z'
            New-TestRelease -Id 3 -Published '2026-11-12T00:00:00Z' -Prerelease $true
            New-TestRelease -Id 4 -Published '2026-11-13T00:00:00Z' -Draft $true
        )
        (Select-WatchedRelease -Releases $releases -IncludePrereleases $false).id | Should -Be 2
        (Select-WatchedRelease -Releases $releases -IncludePrereleases $true).id | Should -Be 3
    }

    It 'skips releases of other mods in the same repository' {
        $releases = @(
            [pscustomobject]@{ id = 1; draft = $false; prerelease = $false; published_at = '2026-11-01T00:00:00Z'; assets = @([pscustomobject]@{ name = 'KenshiRaces-0.21.0.zip' }) }
            [pscustomobject]@{ id = 2; draft = $false; prerelease = $false; published_at = '2026-11-02T00:00:00Z'; assets = @([pscustomobject]@{ name = 'KenshiRacesLeoma-0.21.0.zip' }) }
            [pscustomobject]@{ id = 3; draft = $false; prerelease = $true; published_at = '2026-11-03T00:00:00Z'; assets = @([pscustomobject]@{ name = 'KenshiRaces-beta.zip' }) }
        )
        (Select-WatchedRelease -Releases $releases -IncludePrereleases $false -AssetPattern 'KenshiRaces-*.zip').id | Should -Be 1
        (Select-WatchedRelease -Releases $releases -IncludePrereleases $false -AssetPattern 'KenshiRacesLeoma-*.zip').id | Should -Be 2
        Select-WatchedRelease -Releases $releases -IncludePrereleases $false -AssetPattern 'KenshiAnimations-*.zip' | Should -BeNullOrEmpty
    }

    It 'returns nothing when there is no eligible release' {
        Select-WatchedRelease -Releases @(New-TestRelease -Id 1 -Published '2026-11-01T00:00:00Z' -Draft $true) -IncludePrereleases $false |
            Should -BeNullOrEmpty
    }

    It 'needs exactly one matching asset and ignores checksum files' {
        $assets = @([pscustomobject]@{ name = 'Mod-1.0.zip' }, [pscustomobject]@{ name = 'Mod-1.0.zip.sha256' })
        (Select-ReleaseAsset -Assets $assets -Pattern '*.zip').name | Should -Be 'Mod-1.0.zip'
        { Select-ReleaseAsset -Assets ($assets + [pscustomobject]@{ name = 'Other.zip' }) -Pattern '*.zip' } | Should -Throw
    }
}

Describe 'checksums' {
    BeforeAll {
        $hash = 'a' * 64
        $other = 'b' * 64
    }

    It 'uses the GitHub asset digest' {
        Get-ExpectedSha256 -Asset ([pscustomobject]@{ digest = "sha256:$hash" }) -Sidecar $null | Should -Be $hash
    }

    It 'uses a .sha256 file' {
        Get-ExpectedSha256 -Asset ([pscustomobject]@{ name = 'Mod.zip' }) -Sidecar "$($hash.ToUpper())  Mod.zip`n" | Should -Be $hash
    }

    It 'refuses when the digest and the file disagree' {
        { Get-ExpectedSha256 -Asset ([pscustomobject]@{ digest = "sha256:$hash" }) -Sidecar "$other  Mod.zip" } | Should -Throw
    }

    It 'refuses when there is nothing to check against' {
        { Get-ExpectedSha256 -Asset ([pscustomobject]@{ digest = $null }) -Sidecar $null } | Should -Throw
    }
}

Describe 'package staging' {
    It 'treats <name> as safe: <safe>' -ForEach @(
        @{ name = 'Mod/About/About.xml'; safe = $true }
        @{ name = 'Mod/../evil.dll'; safe = $false }
        @{ name = '..\evil.dll'; safe = $false }
        @{ name = '/etc/evil'; safe = $false }
        @{ name = 'C:/Windows/evil.dll'; safe = $false }
    ) {
        Test-SafeZipEntry -Name $name | Should -Be $safe
    }

    It 'uploads the single top folder of a ZIP' {
        Get-ContentRootName -EntryNames @('RimshiSkeletons/', 'RimshiSkeletons/About/About.xml') | Should -Be 'RimshiSkeletons'
    }

    It 'uploads the ZIP root when it holds several entries' {
        Get-ContentRootName -EntryNames @('About/About.xml', 'Defs/Things.xml', 'LoadFolders.xml') | Should -BeNullOrEmpty
    }

    It 'extracts only inside the destination' {
        $work = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $work | Out-Null
        try {
            Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
            $zipPath = Join-Path $work 'mod.zip'
            $zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
            $writer = New-Object System.IO.StreamWriter($zip.CreateEntry('Mod/About/About.xml').Open())
            $writer.Write('<ModMetaData/>')
            $writer.Dispose()
            $zip.Dispose()

            $content = Expand-ReleaseZip -ZipPath $zipPath -Destination (Join-Path $work 'content')
            (Split-Path $content -Leaf) | Should -Be 'Mod'
            Test-Path (Join-Path $content 'About/About.xml') | Should -BeTrue
        }
        finally {
            Remove-Item $work -Recurse -Force
        }
    }

    It 'extracts folder entries written with backslashes as folders' {
        $work = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $work | Out-Null
        try {
            Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
            $zipPath = Join-Path $work 'mod.zip'
            $zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
            [void]$zip.CreateEntry('MyMod\')
            $writer = New-Object System.IO.StreamWriter($zip.CreateEntry('MyMod\a.dds').Open())
            $writer.Write('dds')
            $writer.Dispose()
            [void]$zip.CreateEntry('MyMod\textures\empty\')
            $zip.Dispose()

            $content = Expand-ReleaseZip -ZipPath $zipPath -Destination (Join-Path $work 'content')
            (Split-Path $content -Leaf) | Should -Be 'MyMod'
            Get-Content (Join-Path $content 'a.dds') -Raw | Should -Be 'dds'
            Test-Path (Join-Path $content 'textures/empty') -PathType Container | Should -BeTrue
        }
        finally {
            Remove-Item $work -Recurse -Force
        }
    }

    It 'writes an update-only VDF with text steamcmd shows as written' {
        $vdf = New-WorkshopVdf -AppId 294100 -ItemId 3841311958 -ContentFolder 'C:\Temp\Mod' -ChangeNote "Say `"hi`"`r`nline 2\3"
        $vdf | Should -Match '"publishedfileid"\s+"3841311958"'
        $vdf | Should -Match '"contentfolder"\s+"C:/Temp/Mod"'
        $vdf | Should -Match ([regex]::Escape("`"changenote`"`t`t`"Say 'hi' line 2/3`""))
        $vdf | Should -Not -Match '\\'
        $vdf | Should -Not -Match 'title|description|visibility|previewfile'
    }

    It 'builds the change note as the release title and link on one line' {
        $release = [pscustomobject]@{ name = ' Bathhouse 0.1.76 '; tag_name = 'bathhouse-v0.1.76'; html_url = 'https://github.com/o/r/releases/tag/bathhouse-v0.1.76' }
        Get-ChangeNote -Release $release | Should -Be 'Bathhouse 0.1.76 https://github.com/o/r/releases/tag/bathhouse-v0.1.76'
    }

    It 'falls back to the tag when the release has no title' {
        $release = [pscustomobject]@{ name = ''; tag_name = 'bathhouse-v0.1.76'; html_url = 'https://x/y' }
        Get-ChangeNote -Release $release | Should -Be 'bathhouse-v0.1.76 https://x/y'
    }

    It 'names the Meitou versions a Meitou mod runs on' {
        $release = [pscustomobject]@{ name = 'Husbandry 0.11.33'; tag_name = 'husbandry-v0.11.33'; html_url = 'https://x/y' }
        Get-ChangeNote -Release $release -GameVersion '>=0.24.0' | Should -Be 'Husbandry 0.11.33 for Meitou 0.24.0 or newer https://x/y'
    }

    It 'names the cap in the change note when the range has one' {
        $release = [pscustomobject]@{ name = 'Mod 1.0.0'; tag_name = 'mod-v1.0.0'; html_url = 'https://x/y' }
        Get-ChangeNote -Release $release -GameVersion '>=0.24.0 <0.28.0' | Should -Be 'Mod 1.0.0 for Meitou 0.24.0 or newer, below 0.28.0 https://x/y'
    }

    It 'leaves the Meitou versions out of a range without a floor' {
        $release = [pscustomobject]@{ name = 'Mod 1.0.0'; tag_name = 'mod-v1.0.0'; html_url = 'https://x/y' }
        Get-ChangeNote -Release $release -GameVersion '*' | Should -Be 'Mod 1.0.0 https://x/y'
    }

    It 'refuses item ID 0, which would create a new item' {
        { New-WorkshopVdf -AppId 294100 -ItemId 0 -ContentFolder 'C:\Mod' -ChangeNote 'x' } | Should -Throw
    }
}

Describe 'upload state' {
    It 'reads and writes items on an empty state, as on a first run' {
        $state = [pscustomobject]@{}
        Get-ItemState -State $state -Key 'owner/repo#1' | Should -BeNullOrEmpty
        Set-ItemState -State $state -Key 'owner/repo#1' -Value 'v1'
        Set-ItemState -State $state -Key 'owner/repo#1' -Value 'v2'
        Get-ItemState -State $state -Key 'owner/repo#1' | Should -Be 'v2'
    }
}

Describe 'state files' {
    BeforeEach {
        $work = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $work | Out-Null
        $path = Join-Path $work 'state.json'
    }

    AfterEach {
        Remove-Item $work -Recurse -Force
    }

    It 'reads an empty or null file as the default' -ForEach @(@{ text = '' }, @{ text = "  `r`n" }, @{ text = 'null' }) {
        Set-Content -Path $path -Value $text -NoNewline
        $default = [pscustomobject]@{ fresh = $true }
        (Read-JsonFile -Path $path -Default $default).fresh | Should -BeTrue
    }

    It 'replaces a file whole and leaves no temporary file' {
        Write-JsonFile -Path $path -Value ([pscustomobject]@{ 'o/r#1' = 'v1' })
        Write-JsonFile -Path $path -Value ([pscustomobject]@{ 'o/r#1' = 'v2' })
        (Read-JsonFile -Path $path -Default $null).'o/r#1' | Should -Be 'v2'
        @(Get-ChildItem $work).Name | Should -Be @('state.json')
    }
}

Describe 'steamcmd results' {
    It 'reads <case> as <result>' -ForEach @(
        @{ case = 'success'; exit = 0; output = "Logging in using cached credentials.`nUploading content...`nSuccess."; result = 'success' }
        @{ case = 'expired login'; exit = 5; output = 'Cached credentials not found.'; result = 'login-needed' }
        @{ case = 'guard prompt'; exit = 5; output = 'Steam Guard code:'; result = 'login-needed' }
        @{ case = 'error'; exit = 0; output = "ERROR! Failed to update workshop item (Access Denied).`nSuccess."; result = 'failed' }
        @{ case = 'non-zero exit'; exit = 8; output = 'Success.'; result = 'failed' }
    ) {
        Get-SteamUploadResult -ExitCode $exit -Output $output | Should -Be $result
    }
}

Describe 'GitHub token' {
    BeforeEach {
        $script:savedLocalAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    }
    AfterEach {
        $env:LOCALAPPDATA = $script:savedLocalAppData
    }

    It 'reads back a token saved by set-token' {
        Save-GitHubToken -Token (ConvertTo-SecureString 'github_pat_test' -AsPlainText -Force)
        Get-GitHubToken | Should -Be 'github_pat_test'
    }

    It 'sends the saved token to the GitHub API' {
        Save-GitHubToken -Token (ConvertTo-SecureString 'github_pat_test' -AsPlainText -Force)
        (Get-GitHubHeaders)['Authorization'] | Should -Be 'Bearer github_pat_test'
    }

    It 'tells the user to save the token again when the file cannot be read' {
        [void](New-Item -ItemType Directory -Path (Get-DataDir) -Force)
        Set-Content -Path (Get-TokenPath) -Value 'not a saved token'
        { Get-GitHubToken } | Should -Throw '*Run: WorkshopWatcher.ps1 set-token*'
    }

    It 'sends no token when none is saved' {
        (Get-GitHubHeaders).ContainsKey('Authorization') | Should -BeFalse
    }
}

Describe 'MeitouClient line in the description' {
    BeforeAll {
        Mock Write-WatcherLog { }
    }

    It 'names the floor of the game version range' {
        Get-MeitouVersionLine -GameVersion '>=0.27.1' | Should -Be 'Requires MeitouClient 0.27.1 or newer.'
    }

    It 'names the cap when the range has one' {
        Get-MeitouVersionLine -GameVersion '>=0.27.1 <0.28.0' | Should -Be 'Requires MeitouClient 0.27.1 or newer, below 0.28.0.'
    }

    It 'gives no line for a range without a floor' {
        Get-MeitouVersionLine -GameVersion '*' | Should -BeNullOrEmpty
    }

    It 'adds the line at the top of a description without one' {
        Set-MeitouVersionLine -Description "[b]My mod[/b]`nDoes things." -Line 'Requires MeitouClient 0.27.1 or newer.' |
            Should -BeExactly "Requires MeitouClient 0.27.1 or newer.`n`n[b]My mod[/b]`nDoes things."
    }

    It 'replaces an older line in place and keeps the rest' {
        $old = "Intro`r`nRequires MeitouClient 0.26.0 or newer.`r`nMore text`r`nRequires MeitouClient written later by hand"
        Set-MeitouVersionLine -Description $old -Line 'Requires MeitouClient 0.27.1 or newer.' |
            Should -BeExactly "Intro`r`nRequires MeitouClient 0.27.1 or newer.`r`nMore text`r`nRequires MeitouClient written later by hand"
    }

    It 'uploads no description when the line is already current' {
        Get-DescriptionUpdate -GameVersion '>=0.27.1' -Current "Requires MeitouClient 0.27.1 or newer.`n`nText" -Label 'x' | Should -BeNullOrEmpty
    }

    It 'leaves the description alone when Steam does not return it' {
        Get-DescriptionUpdate -GameVersion '>=0.27.1' -Current $null -Label 'x' | Should -BeNullOrEmpty
    }

    It 'leaves a description with a double quote or backslash alone, as steamcmd cannot upload it as written' {
        Get-DescriptionUpdate -GameVersion '>=0.27.1' -Current 'Say "hi"' -Label 'x' | Should -BeNullOrEmpty
        Get-DescriptionUpdate -GameVersion '>=0.27.1' -Current 'C:\Mods' -Label 'x' | Should -BeNullOrEmpty
    }

    It 'leaves a description alone when the line would pass Steam''s length limit' {
        Get-DescriptionUpdate -GameVersion '>=0.27.1' -Current ('a' * 7990) -Label 'x' | Should -BeNullOrEmpty
    }

    It 'reads the game version from the meitou.json at the content root' {
        $folder = Join-Path $TestDrive 'meitou-mod'
        [void](New-Item -ItemType Directory -Path $folder -Force)
        Set-Content -Path (Join-Path $folder 'meitou.json') -Value '{ "id": "x", "gameVersion": ">=0.27.1" }'
        Get-MeitouGameVersion -ContentFolder $folder | Should -Be '>=0.27.1'
    }

    It 'reads no game version for a mod without meitou.json' {
        Get-MeitouGameVersion -ContentFolder $TestDrive | Should -BeNullOrEmpty
    }

    It 'puts the description in the VDF with its line breaks' {
        $vdf = New-WorkshopVdf -AppId 233860 -ItemId 1 -ContentFolder 'C:\Mod' -ChangeNote 'x' -Description "Requires MeitouClient 0.27.1 or newer.`r`n`r`nText"
        $vdf | Should -Match ([regex]::Escape("`"description`"`t`t`"Requires MeitouClient 0.27.1 or newer.`n`nText`""))
    }

    It 'reads the description from Steam and uploads it with the line' {
        Mock Invoke-RestMethod {
            [pscustomobject]@{ response = [pscustomobject]@{ publishedfiledetails = @([pscustomobject]@{ result = 1; description = 'Text' }) } }
        }
        $folder = Join-Path $TestDrive 'steam-mod'
        [void](New-Item -ItemType Directory -Path $folder -Force)
        Set-Content -Path (Join-Path $folder 'meitou.json') -Value '{ "gameVersion": ">=0.27.1" }'
        Mock Get-RepoDescription { $null }
        $item = [pscustomobject]@{ repo = 'o/r'; itemId = 5 }
        $release = [pscustomobject]@{ tag_name = 'mod-v1.0.0' }
        Get-ItemDescriptionUpdate -Item $item -Release $release -ContentFolder $folder -Label 'x' | Should -BeExactly "Requires MeitouClient 0.27.1 or newer.`n`nText"
    }

    It 'leaves the description alone when Steam has no details for the item' {
        Mock Invoke-RestMethod {
            [pscustomobject]@{ response = [pscustomobject]@{ publishedfiledetails = @([pscustomobject]@{ result = 9 }) } }
        }
        Get-WorkshopDescription -ItemId 5 | Should -BeNullOrEmpty
    }
}

Describe 'description kept in the repository' {
    BeforeAll {
        Mock Write-WatcherLog { }
        $script:item = [pscustomobject]@{ repo = 'o/r'; itemId = 5 }
        $script:release = [pscustomobject]@{ tag_name = 'mod-v1.0.0' }
    }

    It 'uploads the repository description with the MeitouClient line, without asking Steam' {
        Mock Get-RepoDescription { "[h1]Mod[/h1]`nText`n" }
        Mock Get-WorkshopDescription { throw 'Steam was asked' }
        $folder = Join-Path $TestDrive 'repo-mod'
        [void](New-Item -ItemType Directory -Path $folder -Force)
        Set-Content -Path (Join-Path $folder 'meitou.json') -Value '{ "gameVersion": ">=0.27.1" }'
        Get-ItemDescriptionUpdate -Item $script:item -Release $script:release -ContentFolder $folder -Label 'x' |
            Should -BeExactly "Requires MeitouClient 0.27.1 or newer.`n`n[h1]Mod[/h1]`nText"
        Should -Invoke Get-RepoDescription -ParameterFilter { $Repo -eq 'o/r' -and $ItemId -eq 5 -and $Ref -eq 'mod-v1.0.0' }
    }

    It 'uploads the repository description as written for a mod without meitou.json' {
        Mock Get-RepoDescription { 'Plain text' }
        Get-ItemDescriptionUpdate -Item $script:item -Release $script:release -ContentFolder $TestDrive -Label 'x' | Should -BeExactly 'Plain text'
    }

    It 'leaves the description alone when the repository file has a double quote' {
        Mock Get-RepoDescription { 'Say "hi"' }
        Get-ItemDescriptionUpdate -Item $script:item -Release $script:release -ContentFolder $TestDrive -Label 'x' | Should -BeNullOrEmpty
    }

    It 'prefers the item''s own file to description.txt' {
        Mock Get-RepoFile { if ($Path -eq 'docs/workshop/5.txt') { 'own' } else { 'shared' } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' | Should -Be 'own'
    }

    It 'falls back to description.txt' {
        Mock Get-RepoFile { if ($Path -eq 'docs/workshop/description.txt') { 'shared' } else { $null } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' | Should -Be 'shared'
    }

    It 'reads a .bbcode file like a .txt one' {
        Mock Get-RepoFile { if ($Path -eq 'docs/workshop/description.bbcode') { 'bbcode' } else { $null } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' | Should -Be 'bbcode'
    }

    It 'prefers the item''s own .bbcode file to description.txt' {
        Mock Get-RepoFile { if ($Path -eq 'docs/workshop/5.bbcode') { 'own' } elseif ($Path -eq 'docs/workshop/description.txt') { 'shared' } else { $null } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' | Should -Be 'own'
    }

    It 'prefers .txt to .bbcode for the same name' {
        Mock Get-RepoFile { if ($Path -eq 'docs/workshop/description.txt') { 'txt' } elseif ($Path -eq 'docs/workshop/description.bbcode') { 'bbcode' } else { $null } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' | Should -Be 'txt'
    }

    It 'decodes a file from GitHub''s contents API at the tag' {
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes([char]0xFEFF + "Caf$([char]0xE9) text"))
        Mock Invoke-GitHubJson { [pscustomobject]@{ content = $encoded.Insert(4, "`n") } }
        Get-RepoFile -Repo 'o/r' -Path 'docs/workshop/description.txt' -Ref 'mod-v1.0.0' | Should -BeExactly "Caf$([char]0xE9) text"
        Should -Invoke Invoke-GitHubJson -ParameterFilter { $Path -eq 'repos/o/r/contents/docs/workshop/description.txt?ref=mod-v1.0.0' }
    }
}

Describe 'description from the default branch and forced runs' {
    It 'reads the default branch when the release''s tag has no description file' {
        Mock Get-RepoFile { if ($Ref -eq '' -and $Path -eq 'docs/workshop/5.txt') { 'on beta' } else { $null } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'mod-v1.0.0' | Should -Be 'on beta'
    }

    It 'prefers the tag''s file to the default branch''s' {
        Mock Get-RepoFile { if ($Ref -eq 'mod-v1.0.0' -and $Path -eq 'docs/workshop/description.txt') { 'at tag' } elseif ($Ref -eq '') { 'on beta' } else { $null } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'mod-v1.0.0' | Should -Be 'at tag'
    }

    It 'asks GitHub for the default branch without a ref' {
        Mock Invoke-GitHubJson { [pscustomobject]@{ content = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('x')) } }
        Get-RepoFile -Repo 'o/r' -Path 'docs/workshop/description.txt' -Ref '' | Should -Be 'x'
        Should -Invoke Invoke-GitHubJson -ParameterFilter { $Path -eq 'repos/o/r/contents/docs/workshop/description.txt' }
    }

    It 'limits a run to the item given' {
        $items = @([pscustomobject]@{ itemId = 1 }, [pscustomobject]@{ itemId = 2 })
        @(Select-RunItems -Items $items -ItemId 2).itemId | Should -Be @(2)
        @(Select-RunItems -Items $items -ItemId 0).Count | Should -Be 2
    }

    It 'uploads an already uploaded release again with -Force' {
        Mock Write-WatcherLog { }
        Mock Get-LatestRelease { [pscustomobject]@{ id = 7; tag_name = 'v7' } }
        Mock Publish-ReleaseToWorkshop { }
        $item = [pscustomobject]@{ repo = 'o/r'; itemId = 5 }
        $state = [pscustomobject]@{ 'o/r#5' = [pscustomobject]@{ releaseId = 7 } }
        Publish-WatchedItem -Config $null -Item $item -State $state -Preview $false -Force $false
        Should -Invoke Publish-ReleaseToWorkshop -Times 0 -Exactly
        Publish-WatchedItem -Config $null -Item $item -State $state -Preview $false -Force $true
        Should -Invoke Publish-ReleaseToWorkshop -Times 1 -Exactly
    }
}

Describe 'description named by the mod folder' {
    It 'reads the mod folder''s file for a repository releasing several mods' {
        Mock Get-RepoFile { if ($Path -eq 'docs/workshop/KenshiRacesLeoma.txt') { 'leoma' } else { $null } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' -ModFolder 'KenshiRacesLeoma' | Should -Be 'leoma'
    }

    It 'prefers the item ID to the mod folder, and the mod folder to description' {
        Mock Get-RepoFile { switch ($Path) { 'docs/workshop/5.bbcode' { 'id' } 'docs/workshop/Mod.txt' { 'folder' } 'docs/workshop/description.txt' { 'shared' } default { $null } } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' -ModFolder 'Mod' | Should -Be 'id'
        Mock Get-RepoFile { switch ($Path) { 'docs/workshop/Mod.txt' { 'folder' } 'docs/workshop/description.txt' { 'shared' } default { $null } } }
        Get-RepoDescription -Repo 'o/r' -ItemId 5 -Ref 'v1' -ModFolder 'Mod' | Should -Be 'folder'
    }

    It 'passes the unpacked folder''s name as the mod folder' {
        Mock Get-RepoDescription { 'text' }
        $folder = Join-Path $TestDrive 'KenshiRacesLeoma'
        [void](New-Item -ItemType Directory -Path $folder -Force)
        $item = [pscustomobject]@{ repo = 'o/r'; itemId = 5 }
        $release = [pscustomobject]@{ tag_name = 'kenshi-races-leoma-v1.0.0' }
        Get-ItemDescriptionUpdate -Item $item -Release $release -ContentFolder $folder -Label 'x' | Should -Be 'text'
        Should -Invoke Get-RepoDescription -ParameterFilter { $ModFolder -eq 'KenshiRacesLeoma' }
    }
}
