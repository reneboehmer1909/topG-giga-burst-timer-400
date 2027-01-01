@echo off
rem Installs the newest topG-giga-burst-timer-400 from GitHub into your ESO AddOns folder.
rem Close the game first (or log out to the character list), then double-click this file.
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex ((Get-Content -Raw -LiteralPath '%~f0') -replace '(?s)^.*?\n#PS#\r?\n', '')"
echo.
pause
exit /b
#PS#
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$name = 'topG-giga-burst-timer-400'
$repo = 'reneboehmer1909/topG-giga-burst-timer-400'

# The AddOns folder: Documents\Elder Scrolls Online\live\AddOns, also when Documents is in OneDrive.
$addons = $env:TOPG_ADDONS
if (-not $addons) { $addons = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Elder Scrolls Online\live\AddOns' }
if (-not (Test-Path -LiteralPath $addons)) {
    Write-Host "The AddOns folder was not found: $addons"
    Write-Host 'Nothing was changed.'
    return
}
$target = Join-Path $addons $name
$manifest = Join-Path $target "$name.txt"
$have = 'not installed'
if (Test-Path -LiteralPath $manifest) {
    $line = Get-Content -LiteralPath $manifest | Where-Object { $_ -match '^## Version:' } | Select-Object -First 1
    if ($line) { $have = ($line -replace '^## Version:', '').Trim() }
}

try {
    $latest = (Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -UseBasicParsing).tag_name
} catch {
    Write-Host 'GitHub could not be reached. Nothing was changed.'
    Write-Host $_.Exception.Message
    return
}
$newest = $latest.TrimStart('v')
Write-Host "Installed: $have"
Write-Host "Newest:    $newest"
if ($have -eq $newest) {
    Write-Host 'You already have the newest version.'
    return
}

$work = Join-Path $env:TEMP ('topg-update-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$old = Join-Path $addons "$name.old"
try {
    $zip = Join-Path $work 'addon.zip'
    Write-Host 'Downloading ...'
    Invoke-WebRequest -Uri "https://github.com/$repo/releases/download/$latest/$name.zip" -OutFile $zip -UseBasicParsing
    Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $work 'new')
    $new = Join-Path $work "new\$name"
    $newManifest = Join-Path $new "$name.txt"
    if (-not (Test-Path -LiteralPath $newManifest)) { throw 'The download does not look like the addon.' }
    $line = Get-Content -LiteralPath $newManifest | Where-Object { $_ -match '^## Version:' } | Select-Object -First 1
    if (($line -replace '^## Version:', '').Trim() -ne $newest) { throw 'The download is not the version GitHub names as the newest.' }

    # The old version is only removed once the new one is in place.
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
    if (Test-Path -LiteralPath $target) { Rename-Item -LiteralPath $target -NewName "$name.old" }
    try {
        Copy-Item -LiteralPath $new -Destination $target -Recurse
    } catch {
        if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
        if (Test-Path -LiteralPath $old) { Rename-Item -LiteralPath $old -NewName $name }
        throw
    }
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
    Write-Host "Updated to $newest."
    Write-Host 'Your settings are kept. Start the game; if it was running, log out to the character list and back in.'
    Write-Host 'The other addons this one needs (libraries, SuperStar) are not touched: keep them up to date with Minion.'
} catch {
    Write-Host 'The update did not work. Your installed version was left as it was.'
    Write-Host $_.Exception.Message
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
