# Brings everything on the Dock VPS up to date: the Dock server first, then the website.
# Run it in PowerShell as administrator.
# Swaps Dock Server's own files for the newest ones. If the server doesn't come back up, the old files go back.
function Update-DockServer($Dir, $Repo, $Tmp) {
  $listening = { [bool]@(Get-NetTCPConnection -State Listen -LocalPort 8443 -ErrorAction SilentlyContinue).Count }
  $waitFor = { param($want, $sec) $end = (Get-Date).AddSeconds($sec); while ((& $listening) -ne $want -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 700 }; (& $listening) -eq $want }
  $halt = { Stop-ScheduledTask -TaskName 'Dock Server' -ErrorAction SilentlyContinue; Get-Process 'dock-server' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; [void](& $waitFor $false 15) }
  if (-not (Test-Path (Join-Path $Dir 'dock-server.exe'))) { throw "dock-server.exe is missing from the Dock Server folder. Your antivirus may have removed it. Send a screenshot of this window." }
  Write-Host '  Downloading the Dock server...'
  $z = Join-Path $Tmp 'server.zip'; Invoke-WebRequest "$Repo/website/server.zip" -OutFile $z -UseBasicParsing
  $want = ([string](Invoke-RestMethod "$Repo/website/server.zip.sha256" -TimeoutSec 15)).Trim().ToLower()
  if ((Get-FileHash $z -Algorithm SHA256).Hash.ToLower() -ne $want) { throw 'The download is incomplete. Run the command again.' }
  $new = Join-Path $Tmp 'server'; Expand-Archive $z $new
  $list = Get-Content (Join-Path $new 'files.json') -Raw | ConvertFrom-Json; $change = @()
  foreach ($x in $list.files) {
    if ($x.n -notmatch '^[a-z0-9]+\.(js|xml)$') { throw 'The download is damaged. Run the command again.' }
    if ((Get-FileHash (Join-Path $new $x.n) -Algorithm SHA256).Hash.ToLower() -ne $x.h) { throw 'The download is damaged. Run the command again.' }
    $at = Join-Path $Dir $x.n
    if (-not (Test-Path $at) -or (Get-FileHash $at -Algorithm SHA256).Hash.ToLower() -ne $x.h) { $change += $x.n }
  }
  if (-not $change.Count) {
    if (-not (& $listening)) { Start-ScheduledTask -TaskName 'Dock Server'; if (-not (& $waitFor $true 60)) { throw "The Dock server isn't answering. Send a screenshot of this window." } }
    Write-Host "  The Dock server already has the newest version ($($list.v))." -ForegroundColor Green; return
  }
  Write-Host '  Installing it. Dock goes offline for a few seconds...'
  $old = Join-Path $Tmp 'old'; New-Item -ItemType Directory $old | Out-Null
  foreach ($n in $change) { $at = Join-Path $Dir $n; if (Test-Path $at) { Copy-Item $at (Join-Path $old $n) } }
  $why = ''
  try {
    & $halt
    foreach ($n in $change) { Copy-Item (Join-Path $new $n) (Join-Path $Dir $n) -Force }
    if ($change -contains 'task.xml') { Register-ScheduledTask -TaskName 'Dock Server' -Xml (Get-Content (Join-Path $Dir 'task.xml') -Raw) -Force | Out-Null }
    Start-ScheduledTask -TaskName 'Dock Server'
    if (-not (& $waitFor $true 60)) { $why = "the new version didn't start" }
  } catch { $why = $_.Exception.Message }
  if ($why) {
    & $halt
    foreach ($n in $change) { $b = Join-Path $old $n; $at = Join-Path $Dir $n; if (Test-Path $b) { Copy-Item $b $at -Force } elseif (Test-Path $at) { Remove-Item $at -Force } }
    if ($change -contains 'task.xml' -and (Test-Path (Join-Path $old 'task.xml'))) { Register-ScheduledTask -TaskName 'Dock Server' -Xml (Get-Content (Join-Path $old 'task.xml') -Raw) -Force | Out-Null }
    Start-ScheduledTask -TaskName 'Dock Server'; $back = & $waitFor $true 60
    throw "The Dock server couldn't be updated: $why. $(if ($back) { 'The old version is back and running.' } else { "The old files are back, but it isn't answering yet." }) Send a screenshot of this window."
  }
  Set-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DockServer' -Name DisplayVersion -Value $list.v -ErrorAction SilentlyContinue
  Write-Host "  The Dock server is up to date and running (version $($list.v))." -ForegroundColor Green
}

function Update-DockVps {
  param([string]$Domain)
  $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  function Stop-Here($t) { Write-Host ''; Write-Host "  STOPPED: $t" -ForegroundColor Yellow; Write-Host '' }
  Write-Host ''; Write-Host '  Dock VPS update' -ForegroundColor Cyan; Write-Host ''
  $me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Stop-Here 'Close this window, right-click PowerShell, and pick "Run as administrator".'; return }
  if (-not (Test-Path (Join-Path $env:ProgramFiles 'Dock Server\main.js'))) { Stop-Here "Dock Server isn't on this computer. Run this on your VPS, not on your own PC."; return }

  # GitHub can hand out a copy that is a few minutes old, so ask for the exact newest version
  $repo = 'https://raw.githubusercontent.com/JustMoosy/Dock/main'
  try { $sha = [string](Invoke-RestMethod 'https://api.github.com/repos/JustMoosy/Dock/commits/main' -TimeoutSec 15).sha; if ($sha -match '^[0-9a-f]{40}$') { $repo = "https://raw.githubusercontent.com/JustMoosy/Dock/$sha" } } catch { }
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('dockvps-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
  try {
    Update-DockServer (Join-Path $env:ProgramFiles 'Dock Server') $repo $tmp
    $conf = Join-Path $env:ProgramFiles 'Dock Website\Caddyfile'
    if (-not $Domain -and (Test-Path $conf)) { $l = Get-Content $conf | Where-Object { $_ -match '^([a-z0-9.-]+\.[a-z0-9-]+) \{$' } | Select-Object -First 1; if ($l) { $Domain = ($l -split ' ')[0] } }
    if (-not $Domain) { Write-Host '  There is no website on this VPS, so only the server was updated.'; return }
    $web = [string](Invoke-RestMethod "$repo/website/setup.ps1")
  } catch {
    $m = $_.Exception.Message
    if ($m -match 'virus|unwanted software') { $m = "Your antivirus blocked a file, so nothing was changed. Leave the antivirus on. Open Windows Security, Virus & threat protection, Protection history, and send a screenshot of the newest entry." }
    Stop-Here $m; return
  } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  $DockWebsiteTest = $false; $domain = $Domain
  Invoke-Expression $web
}
if (-not $DockVpsTest) { Update-DockVps $domain }
