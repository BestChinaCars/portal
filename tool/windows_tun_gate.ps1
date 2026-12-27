# Read-only Windows multi-uplink check. Run from the signed-in Portal account
# with TUN already up. No changes to NIC state, sharing, routes or the app.
param(
    [string]$Wan = 'WAN', [string]$Secondary = 'Wi-Fi', [string]$SharedLan = 'LAN',
    [string]$Tun = 'Portal', [string]$LanIP = '192.168.137.1',
    [string]$PortalDir = 'C:\Program Files\Portal',
    [string]$LogDir = "$env:APPDATA\Portal\Portal\logs"
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
function Get-State {
    $core = @(Get-Process FlClashCore | Where-Object Path -eq "$PortalDir\FlClashCore.exe")
    if ($core.Count -ne 1) { throw 'Expected one installed Portal core' }
    $routes = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0'
    foreach ($alias in $Wan, $Secondary, $SharedLan, $Tun) {
        $ip = Get-NetIPInterface -InterfaceAlias $alias -AddressFamily IPv4 -PolicyStore ActiveStore
        if ($ip.ConnectionState -ne 'Connected') { throw "$alias not connected" }
        if (($alias -in $Wan, $Secondary) -and ($alias -notin $routes.InterfaceAlias)) { throw "No default on $alias" }
        if ($alias -eq $Wan -and $ip.Forwarding -ne 'Enabled') { throw 'Forwarding WAN condition not reproduced' }
        if ($alias -eq $Secondary -and ($ip.Forwarding -ne 'Disabled' -or $ip.WeakHostSend -ne 'Disabled')) {
            throw 'No strong secondary uplink'
        }
        Write-Host "$alias index=$($ip.InterfaceIndex) metric=$($ip.InterfaceMetric) forwarding=$($ip.Forwarding)"
    }
    if ($LanIP -notin (Get-NetIPAddress -InterfaceAlias $SharedLan -AddressFamily IPv4).IPAddress) { throw 'Shared LAN address missing' }
    if ('198.18.0.1' -notin (Get-NetIPAddress -InterfaceAlias $Tun -AddressFamily IPv4).IPAddress) { throw 'Portal TUN address missing' }
    if (-not (Get-NetRoute -InterfaceAlias $Tun -AddressFamily IPv4 | Where-Object NextHop -eq '198.18.0.2')) { throw 'No Portal auto-routes' }
    Write-Host "$(Get-Date -Format o) core=$($core[0].Id) SHA256=$((Get-FileHash $core[0].Path).Hash)"
    return $core[0].Id
}

# Read exactly the deltas, including new files created by log rotation.
function Get-NewLines($offsets) {
    foreach ($log in Get-ChildItem -LiteralPath $LogDir -Filter 'Portal_*.log') {
        $from = [long]$offsets[$log.Name]
        if ($log.Length -lt $from) { $from = 0 }
        if ($log.Length -eq $from) { continue }
        Write-Host "$($log.Name) bytes $from..$($log.Length)"
        $file = [IO.File]::Open($log.FullName, 'Open', 'Read', 'ReadWrite,Delete')
        try {
            $file.Position = $from
            $bytes = [IO.BinaryReader]::new($file).ReadBytes([int]($log.Length - $from))
            [Text.Encoding]::UTF8.GetString($bytes) -split "`n"
        } finally { $file.Dispose() }
    }
}

$before = Get-State
$offsets = @{}
Get-ChildItem -LiteralPath $LogDir -Filter 'Portal_*.log' | ForEach-Object { $offsets[$_.Name] = $_.Length }
$problems = @()
foreach ($domain in 'www.baidu.com', 'dns.google', 'cloudflare-dns.com') {
    try {
        $a = @(Resolve-DnsName $domain -Type A -DnsOnly -QuickTimeout -Server '198.18.0.2' | Where-Object Type -eq A)
        if (!$a) { throw 'No A answer' }
        Write-Host "$domain DNS=$($a.IPAddress -join ',')"
    } catch { $problems += "DNS $domain" }
}
foreach ($domain in 'www.baidu.com', 'www.google.com') {
    $response = curl.exe --noproxy '*' -sS -m 8 -o NUL -w '%{http_code} %{local_ip}' "https://$domain/"
    Write-Host "$domain code/source=$response exit=$LASTEXITCODE"
    if ($LASTEXITCODE -ne 0 -or $response -ne '200 198.18.0.1') { $problems += "HTTPS via TUN: $domain" }
}
Start-Sleep -Seconds 4
if ((Get-State) -ne $before) { throw 'Core changed during the test' }
$lines = @(Get-NewLines $offsets)
if (!$lines.Count) { $problems += 'No fresh logs; enable logging and rerun' }
foreach ($pattern in 'reject loopback', '\(FlClashCore\.exe\) -->') {
    $count = @($lines -match $pattern).Count
    Write-Host "$pattern count=$count"
    if ($count) { $problems += $pattern }
}
if ($problems.Count) { throw ($problems -join '; ') }
Write-Host 'Network checks passed. Verify fresh pings in the active Portal window separately.'
