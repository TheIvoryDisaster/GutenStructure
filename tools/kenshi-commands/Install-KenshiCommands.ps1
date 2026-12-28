# Install-KenshiCommands: makes Publish-KenshiMod, Update-KenshiMod, Update-SteamWorkshop and Start-Kenshi load in every new PowerShell
# window, in Windows PowerShell and PowerShell 7 alike, by adding one marked block to both shells' profiles (profile.ps1 in
# Documents\WindowsPowerShell and Documents\PowerShell). Run again to point the block at another clone; -Uninstall removes it. A profile
# that already loads tools\kenshi-commands outside the block is left as it is. Run it from this folder, or from a mod repo's
# tools\Install-KenshiCommands.ps1, which clones GutenStructure first.
#
#   powershell -ExecutionPolicy Bypass -File tools\kenshi-commands\Install-KenshiCommands.ps1
#   powershell -ExecutionPolicy Bypass -File tools\kenshi-commands\Install-KenshiCommands.ps1 -Uninstall
param(
    [string]$Commands = $PSScriptRoot,
    [switch]$Uninstall
)

$script:KenshiBlockStart = '# >>> Kenshi commands (GutenStructure docs/kenshi-commands.md) >>>'
$script:KenshiBlockEnd = '# <<< Kenshi commands <<<'
$script:KenshiCommandNames = 'Publish-KenshiMod', 'Update-KenshiMod', 'Update-SteamWorkshop', 'Start-Kenshi'

# The block a profile gets for the commands in $Commands.
function Get-KenshiProfileBlock([string]$Commands) {
    $names = ($script:KenshiCommandNames | ForEach-Object { "'$_'" }) -join ', '
    return @(
        $script:KenshiBlockStart
        "`$kenshiCommands = '$($Commands -replace "'", "''")'"
        "foreach (`$kenshiCommand in $names) { . (Join-Path `$kenshiCommands `"`$kenshiCommand.ps1`") }"
        $script:KenshiBlockEnd
    ) -join "`r`n"
}

# A profile's text with the block put in (replacing an old one) or, with $Block empty, taken out. Text that loads kenshi-commands
# outside the block is returned unchanged.
function Set-KenshiProfileBlock([string]$Text, [string]$Block) {
    if ($null -eq $Text) { $Text = '' }
    $pattern = '(?s)\r?\n?' + [regex]::Escape($script:KenshiBlockStart) + '.*?' + [regex]::Escape($script:KenshiBlockEnd) + '\r?\n?'
    $without = [regex]::Replace($Text, $pattern, "`r`n").Trim("`r", "`n")
    if ($without -match '(?i)kenshi-commands') { return $Text }
    if (-not $Block) { return $(if ($without) { $without + "`r`n" } else { '' }) }
    if (-not $without) { return $Block + "`r`n" }
    return $without + "`r`n`r`n" + $Block + "`r`n"
}

# Both shells' all-hosts profiles for the current user.
function Get-KenshiProfilePaths {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    return @(
        (Join-Path $documents 'WindowsPowerShell\profile.ps1')
        (Join-Path $documents 'PowerShell\profile.ps1')
    )
}

function Install-KenshiCommands([string]$Commands, [switch]$Uninstall) {
    $Commands = (Resolve-Path $Commands).Path
    foreach ($name in $script:KenshiCommandNames) {
        if (-not (Test-Path (Join-Path $Commands "$name.ps1"))) { Write-Host "No $name.ps1 in $Commands" -ForegroundColor Red; return }
    }
    $block = if ($Uninstall) { '' } else { Get-KenshiProfileBlock $Commands }
    foreach ($path in Get-KenshiProfilePaths) {
        $old = if (Test-Path $path) { Get-Content $path -Raw } else { '' }
        $new = Set-KenshiProfileBlock $old $block
        if ($new -eq $old) {
            if ($old -match '(?i)kenshi-commands') { Write-Host "$path already loads the commands outside the block: left as it is" -ForegroundColor Yellow }
            else { Write-Host "$path unchanged" }
            continue
        }
        New-Item -ItemType Directory -Force (Split-Path $path -Parent) | Out-Null
        Set-Content -Path $path -Value $new -NoNewline -Encoding UTF8
        Write-Host "$path $(if ($Uninstall) { 'no longer loads' } else { 'loads' }) the Kenshi commands" -ForegroundColor Green
    }
    if (-not $Uninstall) { Write-Host "Open a new PowerShell window to use $($script:KenshiCommandNames -join ', ')." -ForegroundColor Cyan }
}

if ($MyInvocation.InvocationName -ne '.') { Install-KenshiCommands $Commands -Uninstall:$Uninstall }
