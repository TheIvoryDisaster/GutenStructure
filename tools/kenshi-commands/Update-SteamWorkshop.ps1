# Update-SteamWorkshop: runs the installed Workshop Watcher now, so new GitHub releases reach their Steam Workshop items without waiting
# for its schedule (docs/workshop-watcher.md). Arguments go to the watcher's run command.
#
#   Update-SteamWorkshop                       upload every watched item with a new release
#   Update-SteamWorkshop -DryRun               say what it would upload
#   Update-SteamWorkshop -Force -ItemId <id>   upload one item's newest release again (e.g. a new description)

# The installed watcher: Workshop Watcher's installer puts it here.
function Get-KenshiWatcherScript { return (Join-Path $env:LOCALAPPDATA 'WorkshopWatcher\WorkshopWatcher.ps1') }

function Update-SteamWorkshop {
    $watcher = Get-KenshiWatcherScript
    if (-not (Test-Path $watcher)) {
        Write-Host "Workshop Watcher is not installed ($watcher): see GutenStructure docs/workshop-watcher.md, Install." -ForegroundColor Yellow
        return
    }
    # Windows PowerShell, as the watcher's scheduled task runs it.
    powershell -NoProfile -ExecutionPolicy Bypass -File $watcher run @args
}
