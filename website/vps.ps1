# Brings everything on the Dock VPS up to date: the Dock server first, then the website.
# Run it in PowerShell as administrator.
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
    Write-Host '  Downloading the Dock server...'
    $f = Join-Path $tmp 'Dock-Server-Setup.exe'
    Invoke-WebRequest "$repo/Dock-Server-Setup.exe" -OutFile $f -UseBasicParsing
    $want = ([string](Invoke-RestMethod "$repo/website/server.sha256" -TimeoutSec 15)).Trim().ToLower()
    if ((Get-FileHash $f -Algorithm SHA256).Hash.ToLower() -ne $want) { throw 'The download is incomplete. Run the command again.' }
    Write-Host '  Installing it. Dock goes offline for a few seconds...'
    $p = Start-Process $f -ArgumentList '/S' -Wait -PassThru
    if ($p.ExitCode) { throw "The Dock server didn't install (code $($p.ExitCode))." }
    $end = (Get-Date).AddSeconds(60); $up = $false
    while (-not $up -and (Get-Date) -lt $end) { Start-Sleep 2; $up = [bool]@(Get-NetTCPConnection -State Listen -LocalPort 8443 -ErrorAction SilentlyContinue).Count }
    if (-not $up) { throw "The Dock server was installed but isn't answering yet. Send a screenshot of this window." }
    Write-Host '  The Dock server is up to date and running.' -ForegroundColor Green
    $conf = Join-Path $env:ProgramFiles 'Dock Website\Caddyfile'
    if (-not $Domain -and (Test-Path $conf)) { $l = Get-Content $conf | Where-Object { $_ -match '^([a-z0-9.-]+\.[a-z0-9-]+) \{$' } | Select-Object -First 1; if ($l) { $Domain = ($l -split ' ')[0] } }
    if (-not $Domain) { Write-Host '  There is no website on this VPS, so only the server was updated.'; return }
    $web = [string](Invoke-RestMethod "$repo/website/setup.ps1")
  } catch { Stop-Here $_.Exception.Message; return } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  $DockWebsiteTest = $false; $domain = $Domain
  Invoke-Expression $web
}
if (-not $DockVpsTest) { Update-DockVps $domain }
