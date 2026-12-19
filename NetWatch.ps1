<#
NetWatch.ps1 - Logs connectivity once per second to pinpoint WHERE intermittent drops happen.

  Hop tested          If it fails...
  -----------------   ------------------------------------------------------
  Wi-Fi link state    Laptop lost association (RF, interference, deauth, AP reboot)
  Default gateway     Router / Wi-Fi side problem (LAN)
  1.1.1.1 + 8.8.8.8   Gateway OK but internet gone -> modem / ISP (WAN)
  DNS lookup          Internet OK but names don't resolve -> DNS problem

Usage (normal PowerShell window is fine):
  powershell -ExecutionPolicy Bypass -File .\NetWatch.ps1
  powershell -ExecutionPolicy Bypass -File .\NetWatch.ps1 -LogDir C:\NetWatch -DnsTestName example.com

Stop with Ctrl+C. A summary prints and the CSV + event log stay in LogDir.
Note for some understanding: netsh output is parsed in English. On Windows 11 24H2+, SSID/BSSID only show if
Location services are on.
#>

param(
    [string]$LogDir      = "$env:USERPROFILE\NetWatch",
    [string]$DnsTestName = "example.com",
    [int]$IntervalMs     = 1000
)

New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$stamp  = Get-Date -Format "yyyyMMdd_HHmmss"
$csv    = Join-Path $LogDir "netwatch_$stamp.csv"
$evtLog = Join-Path $LogDir "netwatch_events_$stamp.log"

function Get-DefaultRoute {
    Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
        Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
}

function Get-WifiInfo {
    $h = @{}
    foreach ($line in (netsh wlan show interfaces 2>$null)) {
        if ($line -match '^\s*([^:]+?)\s*:\s*(.*)$') {
            $k = $matches[1].Trim()
            if (-not $h.ContainsKey($k)) { $h[$k] = $matches[2].Trim() }
        }
    }
    $bssid = if ($h['AP BSSID']) { $h['AP BSSID'] } else { $h['BSSID'] }
    [pscustomobject]@{
        State   = $h['State']
        SSID    = $h['SSID']
        BSSID   = $bssid
        Signal  = $h['Signal']
        Channel = $h['Channel']
        Band    = $h['Band']
    }
}

function Write-Event([string]$msg, [string]$color = 'Yellow') {
    $line = "{0}  {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $msg
    Add-Content -Path $evtLog -Value $line
    Write-Host $line -ForegroundColor $color
}

# Caching last-known gateway/DNS so we keep testing them while the link is down
$route   = Get-DefaultRoute
$gateway = if ($route) { $route.NextHop } else { $null }
$dnsSrv  = $null
if ($route) {
    $dnsSrv = (Get-DnsClientServerAddress -InterfaceIndex $route.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses |
              Select-Object -First 1
}
if (-not $dnsSrv) { $dnsSrv = $gateway }

"Timestamp,Gateway,GW_ms,Cloudflare_ms,Google_ms,DNS_ms,WiFiState,SSID,BSSID,Signal,Channel,Band,Verdict" |
    Set-Content -Path $csv -Encoding UTF8

Write-Host "NetWatch started. Gateway=$gateway  DNS=$dnsSrv" -ForegroundColor Cyan
Write-Host "CSV:    $csv"
Write-Host "Events: $evtLog"
Write-Host "Ctrl+C to stop.`n"

$prevVerdict = 'OK'
$outStart    = $null
$outages     = New-Object System.Collections.ArrayList
$prevBssid   = $null
$prevChannel = $null
$ticks = 0; $badTicks = 0

try {
    while ($true) {
        $loopStart = Get-Date
        $ticks++

        # Refresh gateway/DNS if a route exists (handles DHCP changes / roaming)
        $r = Get-DefaultRoute
        if ($r) {
            $gateway = $r.NextHop
            $d = (Get-DnsClientServerAddress -InterfaceIndex $r.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses |
                 Select-Object -First 1
            if ($d) { $dnsSrv = $d }
        }

        # Ping all three targets in parallel (1s timeout each)
        $targets = @($gateway, '1.1.1.1', '8.8.8.8')
        $tasks = foreach ($t in $targets) {
            if ($t) { try { (New-Object System.Net.NetworkInformation.Ping).SendPingAsync($t, 1000) } catch { $null } }
            else { $null }
        }
        $results = foreach ($tk in $tasks) {
            if ($null -eq $tk) { $null; continue }
            try { $tk.Wait(1500) | Out-Null } catch {}
            if ($tk.Status -eq 'RanToCompletion' -and $tk.Result.Status -eq 'Success') { [int]$tk.Result.RoundtripTime } else { $null }
        }
        $gwMs, $cfMs, $ggMs = $results

        # DNS lookup straight to the configured server (bypasses local cache)
        $dnsMs = $null
        if ($dnsSrv) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            try {
                Resolve-DnsName -Name $DnsTestName -Server $dnsSrv -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | Out-Null
                $dnsMs = [int]$sw.ElapsedMilliseconds
            } catch { $dnsMs = $null }
        }

        $wifi = Get-WifiInfo

        # Decide where the break is
        $wifiDown = ($wifi.State -and $wifi.State -notmatch '^connected$')
        $verdict =
            if     ($wifiDown)                          { 'WIFI_DISCONNECTED' }
            elseif ($null -eq $gwMs)                    { 'LAN_DOWN' }
            elseif ($null -eq $cfMs -and $null -eq $ggMs) { 'WAN_DOWN' }
            elseif ($null -eq $dnsMs)                   { 'DNS_FAIL' }
            elseif ($null -eq $cfMs -or $null -eq $ggMs) { 'PARTIAL_LOSS' }
            else                                        { 'OK' }

        if ($verdict -ne 'OK') { $badTicks++ }

        # Roaming / channel change detection (AP switch, DFS radar channel move, etc.)
        if ($prevBssid -and $wifi.BSSID -and $wifi.BSSID -ne $prevBssid) {
            Write-Event "BSSID CHANGED $prevBssid -> $($wifi.BSSID) (roamed to a different AP/radio)" 'Magenta'
        }
        if ($prevChannel -and $wifi.Channel -and $wifi.Channel -ne $prevChannel) {
            Write-Event "CHANNEL CHANGED $prevChannel -> $($wifi.Channel) (possible DFS radar event or auto-channel)" 'Magenta'
        }
        if ($wifi.BSSID)   { $prevBssid   = $wifi.BSSID }
        if ($wifi.Channel) { $prevChannel = $wifi.Channel }

        # Outage start/end tracking
        if ($prevVerdict -eq 'OK' -and $verdict -ne 'OK') {
            $outStart = Get-Date
            Write-Event "OUTAGE START: $verdict | WiFi=$($wifi.State) SSID=$($wifi.SSID) BSSID=$($wifi.BSSID) Signal=$($wifi.Signal) Ch=$($wifi.Channel)" 'Red'
        } elseif ($prevVerdict -ne 'OK' -and $verdict -ne 'OK' -and $verdict -ne $prevVerdict) {
            Write-Event "  outage changed: $prevVerdict -> $verdict" 'Red'
        } elseif ($prevVerdict -ne 'OK' -and $verdict -eq 'OK') {
            $dur = [math]::Round(((Get-Date) - $outStart).TotalSeconds, 1)
            [void]$outages.Add([pscustomobject]@{ Start = $outStart; Seconds = $dur; FirstVerdict = $script:firstVerdict })
            Write-Event "OUTAGE END after ${dur}s | Signal=$($wifi.Signal) Ch=$($wifi.Channel)" 'Green'
        }
        if ($prevVerdict -eq 'OK' -and $verdict -ne 'OK') { $script:firstVerdict = $verdict }
        $prevVerdict = $verdict

        # CSV row
        $row = @(
            (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $gateway, $gwMs, $cfMs, $ggMs, $dnsMs,
            $wifi.State, $wifi.SSID, $wifi.BSSID, $wifi.Signal, $wifi.Channel, $wifi.Band, $verdict
        ) | ForEach-Object { if ($null -eq $_) { '' } else { '"' + ($_.ToString() -replace '"', '""') + '"' } }
        Add-Content -Path $csv -Value ($row -join ',')

        # Console status line
        $fmt = { param($v) if ($null -eq $v) { ' X ' } else { "{0,3}" -f $v } }
        $color = if ($verdict -eq 'OK') { 'Gray' } else { 'Red' }
        Write-Host ("{0}  GW:{1}ms  1.1.1.1:{2}ms  8.8.8.8:{3}ms  DNS:{4}ms  Sig:{5,-4} Ch:{6,-4} {7}" -f `
            (Get-Date -Format "HH:mm:ss"), (& $fmt $gwMs), (& $fmt $cfMs), (& $fmt $ggMs), (& $fmt $dnsMs),
            $wifi.Signal, $wifi.Channel, $verdict) -ForegroundColor $color

        $elapsed = ((Get-Date) - $loopStart).TotalMilliseconds
        if ($elapsed -lt $IntervalMs) { Start-Sleep -Milliseconds ($IntervalMs - $elapsed) }
    }
}
finally {
    Write-Host "`n===== NetWatch summary =====" -ForegroundColor Cyan
    Write-Host ("Samples: {0}   Bad samples: {1} ({2:P1})" -f $ticks, $badTicks, ($(if ($ticks) { $badTicks / $ticks } else { 0 })))
    Write-Host ("Outages: {0}" -f $outages.Count)
    if ($outages.Count) {
        $outages | Group-Object FirstVerdict | ForEach-Object {
            Write-Host ("  {0,-18} x{1}  avg {2:N1}s" -f $_.Name, $_.Count, (($_.Group | Measure-Object Seconds -Average).Average))
        }
        Write-Host "`nTimes (match these against Wireshark / router / WLAN event logs):"
        $outages | ForEach-Object { Write-Host ("  {0:HH:mm:ss}  {1}s  {2}" -f $_.Start, $_.Seconds, $_.FirstVerdict) }
    }
    Write-Host "`nCSV:    $csv"
    Write-Host "Events: $evtLog"
}
