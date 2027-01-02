# Puts the Dock website on this Windows server, with your own domain and a free https certificate.
# Run it in PowerShell as administrator. Running it again updates the website.
function Install-DockWebsite {
  param([string]$Domain)
  $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $repo = 'https://raw.githubusercontent.com/JustMoosy/Dock/main/website'
  $ver  = '2.11.4'
  $sum  = 'cd5ccfd86a4b40732cf715890d0dca5bf3f63adefec5a7914de85adf240c60ce7e5d2791631b88ef9758e46b23bb1730e020b9c5d696889740b284ffd4788e35'
  $svc  = 'DockWebsite'
  $app  = Join-Path $env:ProgramFiles 'Dock Website'
  $data = Join-Path $env:ProgramData 'Dock Website'
  $exe  = Join-Path $app 'caddy.exe'
  $conf = Join-Path $app 'Caddyfile'
  $site = Join-Path $app 'site'
  function Say($t) { Write-Host "  $t" }
  function Stop-Here($t) { Write-Host ''; Write-Host "  STOPPED: $t" -ForegroundColor Yellow; Write-Host '' }

  Write-Host ''; Write-Host '  Dock website setup' -ForegroundColor Cyan; Write-Host ''
  $me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Stop-Here 'Close this window, right-click PowerShell, and pick "Run as administrator".'; return }

  if (-not $Domain) { $Domain = Read-Host '  Type your domain, like dockchat.com' }
  $Domain = Get-CleanDomain $Domain
  if (-not $Domain) { Stop-Here 'That is not a domain name. It should look like dockchat.com'; return }

  # 1. does the domain point here?
  Say "Checking that $Domain points to this server..."
  $ip = $null
  foreach ($u in 'https://api.ipify.org', 'https://checkip.amazonaws.com') { if (-not $ip) { try { $ip = ([string](Invoke-RestMethod $u -TimeoutSec 15)).Trim() } catch { } } }
  if (-not $ip) { Stop-Here 'This server could not reach the internet to check its own address. Try again in a minute.'; return }
  $a = @(Get-Address $Domain 'A')
  if ($a -notcontains $ip) {
    $now = if ($a.Count) { "Right now it points to $($a -join ', ')." } else { 'Right now it points nowhere.' }
    Stop-Here "$Domain does not point to this server yet. $now`n  Where you bought the domain, add an A record: name @, value $ip.`n  Then wait 10 to 30 minutes and run this again. On Cloudflare, set it to 'DNS only' (grey cloud)."; return
  }
  if (@(Get-Address $Domain 'AAAA').Count) { Stop-Here "$Domain also has an AAAA record, which sends some visitors somewhere else. Delete the AAAA record where you manage the domain, wait 10 minutes, and run this again."; return }
  $names = @($Domain)
  if (@(Get-Address "www.$Domain" 'A') -contains $ip) { $names += "www.$Domain" } else { Say "www.$Domain is not set up, so only $Domain will work. That is fine." }

  # 2. is something else already using the website ports?
  Say 'Checking the website ports, 80 and 443...'
  foreach ($c in @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -in 80, 443 })) {
    $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
    if ($p -and $p.Path -eq $exe) { continue }
    $who = if ($c.OwningProcess -eq 4) { 'Windows web hosting (IIS)' } elseif ($p) { $p.ProcessName } else { 'another program' }
    $l = ''
    if ($c.OwningProcess -eq 4) { try { Import-Module WebAdministration -ErrorAction Stop; $l = (@(Get-Website | Where-Object { $_.State -eq 'Started' } | ForEach-Object { $_.Name }) -join ', ') } catch { } }
    if ($l) { $l = "`n  Websites running in it: $l." }
    Stop-Here "$who is already using port $($c.LocalPort) on this server.$l`n  I did not change anything, so nothing of yours is broken."; return
  }

  # 3. download everything before touching what is installed
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('dockweb-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $tmp | Out-Null
  try {
    Say 'Downloading the website...'
    # GitHub can hand out a copy that is a few minutes old, so ask for the exact newest version
    try { $sha = [string](Invoke-RestMethod 'https://api.github.com/repos/JustMoosy/Dock/commits/main' -TimeoutSec 15).sha; if ($sha -match '^[0-9a-f]{40}$') { $repo = "https://raw.githubusercontent.com/JustMoosy/Dock/$sha/website" } } catch { }
    Invoke-WebRequest "$repo/site.zip" -OutFile "$tmp/site.zip" -UseBasicParsing
    Expand-Archive "$tmp/site.zip" "$tmp/site"
    if (-not (Test-Path "$tmp/site/index.html")) { throw 'The website download is incomplete.' }
    $mark = Join-Path $app 'caddy-version.txt'
    $need = -not ((Test-Path $exe) -and (Test-Path $mark) -and ((Get-Content $mark -Raw).Trim() -eq $ver))
    if ($need) {
      Say 'Downloading Caddy, the program that serves it...'
      Invoke-WebRequest "https://github.com/caddyserver/caddy/releases/download/v$ver/caddy_${ver}_windows_amd64.zip" -OutFile "$tmp/caddy.zip" -UseBasicParsing
      if ((Get-FileHash "$tmp/caddy.zip" -Algorithm SHA512).Hash -ne $sum) { throw 'The Caddy download did not match its checksum, so it was not used.' }
      Expand-Archive "$tmp/caddy.zip" "$tmp/caddy"
    }

    # 4. install
    Say 'Installing...'
    $old = Get-Service $svc -ErrorAction SilentlyContinue
    if ($old) { Stop-DockSite $svc $exe }
    New-Item -ItemType Directory -Force $app, $data | Out-Null
    if ($need) { Copy-Item "$tmp/caddy/caddy.exe" $exe -Force; Set-Content (Join-Path $app 'caddy-version.txt') $ver }
    if (Test-Path $site) { Remove-Item $site -Recurse -Force }
    Copy-Item "$tmp/site" $site -Recurse
    Set-SiteAddress $site $Domain
    [IO.File]::WriteAllText($conf, (New-DockCaddyfile $names $site $data), (New-Object Text.UTF8Encoding $false))
    # certificates stay private: only Windows, administrators and the website's own account can open this folder
    & icacls.exe $data /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-19:(OI)(CI)M' | Out-Null
    if ($LASTEXITCODE) { throw 'Could not set the permissions on the certificate folder.' }
    foreach ($port in 80, 443) {
      $rule = "Dock Website $port"
      if (-not (Get-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue)) { New-NetFirewallRule -DisplayName $rule -Direction Inbound -Protocol TCP -LocalPort $port -Action Allow -Program $exe | Out-Null }
    }
    $run = "`"$exe`" run --config `"$conf`" --adapter caddyfile"
    if (-not $old) { New-Service -Name $svc -BinaryPathName $run -DisplayName 'Dock Website' -Description 'Serves the Dock website.' -StartupType Automatic | Out-Null }
    & sc.exe config $svc obj= 'NT AUTHORITY\LocalService' | Out-Null
    if ($LASTEXITCODE) { throw 'Could not set up the website service.' }
    & sc.exe failure $svc reset= 86400 actions= restart/5000/restart/30000/restart/60000 | Out-Null
    Start-DockSite $svc $exe
  } catch {
    Stop-Here "$($_.Exception.Message)"
    if ((Get-Service $svc -ErrorAction SilentlyContinue).Status -eq 'Stopped') { try { Start-DockSite $svc $exe } catch { } }
    return
  } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }

  # 5. a trusted certificate is only given out if the site can be reached from the internet, so this checks both
  Say 'Getting your free https certificate. This can take 2 minutes...'
  $end = (Get-Date).AddSeconds(150)
  while ((Get-Date) -lt $end) {
    try { $r = Invoke-WebRequest "https://$Domain/" -UseBasicParsing -TimeoutSec 10; if ($r.StatusCode -eq 200 -and $r.Content -match 'Dock') { Write-Host ''; Write-Host "  DONE! Your website is live at https://$Domain" -ForegroundColor Green; Write-Host ''; return } } catch { }
    Start-Sleep 4
  }
  Stop-Here "The website is installed, but the internet cannot reach it yet.`n  In your VPS company's panel, open the firewall for ports 80 and 443 (Goodleaf calls it 'Web Services').`n  Then run this again. If it still stops here, send a screenshot of this window."
  $log = Join-Path $data 'caddy.log'
  if (Test-Path $log) { Get-Content $log -Tail 200 | Where-Object { $_ -match '"level":"error"' } | Select-Object -Last 2 | ForEach-Object { try { $j = $_ | ConvertFrom-Json; Say ("Detail: " + $j.msg + ' ' + $j.error) } catch { } } }
}

# Caddy sometimes starts so fast that Windows misses its "I'm ready" and shows the service as starting forever, while the
# website works fine. So these two go by what the program really does, not by what Windows says about the service.
function Test-DockSite([string]$exe) {
  foreach ($c in @(Get-NetTCPConnection -State Listen -LocalPort 443 -ErrorAction SilentlyContinue)) { $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue; if ($p -and $p.Path -eq $exe) { return $true } }
  $false
}

function Start-DockSite([string]$svc, [string]$exe, [int]$sec = 60) {
  Set-Service $svc -StartupType Automatic
  & sc.exe start $svc | Out-Null
  $end = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $end) { if (Test-DockSite $exe) { return }; Start-Sleep -Milliseconds 700 }
  throw "The website program didn't start. Run the command again. If it stops here again, send a screenshot of this window."
}

function Stop-DockSite([string]$svc, [string]$exe) {
  $isOff = { (Get-Service $svc).Status -eq 'Stopped' -and -not @(Get-Process 'caddy' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }).Count }
  $waitOff = { param($n) $end = (Get-Date).AddSeconds($n); while (-not (& $isOff) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 500 }; & $isOff }
  if (& $isOff) { return }
  if ((Get-Service $svc).Status -eq 'Running') { & sc.exe stop $svc | Out-Null; if (& $waitOff 30) { return } }
  # Windows won't stop a service it thinks is still starting. Switched off first, so Windows doesn't bring it back by itself
  Set-Service $svc -StartupType Disabled
  Get-Process 'caddy' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force -ErrorAction SilentlyContinue
  if (-not (& $waitOff 30)) { Set-Service $svc -StartupType Automatic; throw "The old website program didn't stop. Restart the VPS, then run the command again." }
}

function Get-CleanDomain([string]$d) {
  $d = ($d.Trim().ToLower() -replace '^https?://', '' -replace '[/?#].*$', '' -replace '^www\.', '').TrimEnd('.')
  if ($d.Length -le 253 -and $d -match '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$') { $d } else { '' }
}

# asks a public DNS server, so an old answer saved on this machine does not get in the way
function Get-Address([string]$name, [string]$type) {
  try { Resolve-DnsName $name -Type $type -Server 1.1.1.1 -DnsOnly -ErrorAction Stop | Where-Object { [string]$_.Type -eq $type } | ForEach-Object { [string]$_.IPAddress } } catch { }
}

function Set-SiteAddress([string]$site, [string]$domain) {
  $f = Join-Path $site 'index.html'
  $u = New-Object Text.UTF8Encoding $false
  [IO.File]::WriteAllText($f, [IO.File]::ReadAllText($f, $u).Replace('__SITE__', "https://$domain"), $u)
}

function New-DockCaddyfile([string[]]$names, [string]$site, [string]$data) {
  $s = $site.Replace('\', '/'); $d = $data.Replace('\', '/')
  $t = @"
{
	admin off
	servers {
		protocols h1 h2
	}
	storage file_system "$d/certs"
	log {
		output file "$d/caddy.log" {
			roll_size 5MiB
			roll_keep 3
		}
	}
}

$($names[0]) {
	root * "$s"
	encode zstd gzip
	header {
		Strict-Transport-Security "max-age=2592000"
		X-Content-Type-Options nosniff
		Referrer-Policy strict-origin-when-cross-origin
		-Server
	}
	@framed not path /pay /song
	header @framed X-Frame-Options DENY
	@site not path /app /app/* /pay /song
	header @site Content-Security-Policy "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; connect-src 'self' https://raw.githubusercontent.com; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
	# the card form inside the Dock app. Only the app may show it
	header /pay Content-Security-Policy "default-src 'none'; script-src 'self' https://js.stripe.com https://*.js.stripe.com; style-src 'self' 'unsafe-inline'; font-src 'self'; img-src 'self' data: https://*.stripe.com; connect-src 'self' https://api.stripe.com https://*.stripe.com; frame-src https://js.stripe.com https://*.js.stripe.com https://hooks.stripe.com; frame-ancestors dock:; base-uri 'none'; form-action 'none'"
	# the YouTube player for profile songs. Only Dock may show it
	header /song Content-Security-Policy "default-src 'none'; script-src 'self' https://www.youtube.com https://s.ytimg.com; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-src https://www.youtube-nocookie.com https://www.youtube.com; frame-ancestors 'self' dock:; base-uri 'none'; form-action 'none'"
	header /fonts/* Access-Control-Allow-Origin *
	# the web version of Dock
	@app path /app /app/*
	header @app Content-Security-Policy "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; font-src 'self'; img-src 'self' data: blob: https://*.giphy.com; media-src 'self' data: blob: mediastream:; connect-src 'self' data: blob: wss://$($names[0]) https://api.giphy.com https://raw.githubusercontent.com; worker-src 'self'; frame-src 'self'; manifest-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
	header @app Cross-Origin-Resource-Policy same-origin
	header /app/manifest.webmanifest Content-Type application/manifest+json
	redir /app /app/ permanent
	# pages go without .html. Old links still work
	@home vars_regexp home {uri} ^/index\.html(\?.*)?$
	redir @home /{re.home.1} permanent
	@html vars_regexp html {uri} ^/([a-z0-9-]+)\.html(\?.*)?$
	redir @html /{re.html.1}{re.html.2} permanent
	@pages not path /fonts/* /img/* /app/fonts/* /app/_blob/*
	header @pages Cache-Control "no-cache"
	header /fonts/* Cache-Control "public, max-age=2592000"
	header /img/* Cache-Control "public, max-age=86400"
	header /img/*.mp4 Content-Type video/mp4
	# webhook links, bots and the bot page: passed on to the Dock server on this same machine
	@hooks path_regexp ^/api/((v[0-9]+/)?webhooks|dev|bot)/
	handle @hooks {
		request_body {
			max_size 1MB
		}
		reverse_proxy https://127.0.0.1:8443 {
			transport http {
				tls_insecure_skip_verify
			}
		}
	}
	@live path /app/ws /app/up
	handle @live {
		uri strip_prefix /app
		reverse_proxy https://127.0.0.1:8443 {
			transport http {
				tls_insecure_skip_verify
			}
		}
	}
	@blob path_regexp blob ^/app/_blob/([0-9a-f]{32})
	handle @blob {
		rewrite * /f/{re.blob.1}?
		reverse_proxy https://127.0.0.1:8443 {
			transport http {
				tls_insecure_skip_verify
			}
		}
	}
	# invite links: getdockchat.com/i/CODE
	@inv path_regexp ^/i/[A-Za-z0-9_-]{4,24}/?$
	handle @inv {
		rewrite * /invite.html
		file_server
	}
	handle {
		try_files {path} {path}.html
		file_server
	}
	handle_errors {
		rewrite * /404.html
		file_server
	}
}
"@
  if ($names.Count -gt 1) { $t += "`n`n$($names[1]) {`n`tredir https://$($names[0]){uri} permanent`n}" }
  ($t -replace "`r", '') + "`n"
}

if (-not $DockWebsiteTest) { Install-DockWebsite $domain }
