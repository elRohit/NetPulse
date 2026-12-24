# NetPulse 1.2.2 | Windows PowerShell 5.1+ | Solo lectura
[CmdletBinding()]
param(
    [ValidateSet('Local','Offline','Internet')][string]$Modo = 'Local',
    [string]$Salida = (Join-Path $PSScriptRoot 'Informes')
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$Cards = New-Object System.Collections.Generic.List[string]
$Count = @{ ok=0; warn=0; fail=0; info=0 }
$Names = @{ ok='Correcto'; warn='Revisar'; fail='Prueba fallida'; info='Información / no verificado' }
function Html([object]$Value) { [System.Net.WebUtility]::HtmlEncode([string]$Value) }
function Card([string]$Phase,[string]$Title,[string]$State,[string]$Desc,[string]$Evidence) {
    $Count[$State]++
    Write-Host ('[{0:00}] {1}: {2}' -f ($Cards.Count+1),$Title,$Names[$State])
    $Cards.Add(('<article class="check" data-state="{0}"><span class="status {0}">{1}</span><span class="phase">{2}</span><h3>{3}</h3><p>{4}</p><details><summary>Evidencia técnica</summary><pre>{5}</pre></details></article>' -f $State,(Html $Names[$State]),(Html $Phase),(Html $Title),(Html $Desc),(Html $Evidence)))
}
function Inspect([string]$Phase,[string]$Title,[string]$Description,[scriptblock]$Read) {
    try {
        $raw = (& $Read | Out-String -Width 180).Trim()
        if (-not $raw) {$raw = 'Sin datos devueltos'}
        Card $Phase $Title info $Description $raw
    } catch { Card $Phase $Title info 'Lectura no disponible o bloqueada. No equivale a avería.' $_.Exception.Message }
}
function Ping-Test([string]$Title,[string]$Target) {
    $p = New-Object System.Net.NetworkInformation.Ping
    $times = @(); $lines=@(); $errors=0
    try {
        for ($i=1;$i -le 4;$i++) {
            try {
                $reply = $p.Send($Target,1000)
                $lines += ('{0}: {1} {2} ms' -f $i,$reply.Status,$reply.RoundtripTime)
                if ($reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) { $times += [double]$reply.RoundtripTime }
            } catch { $errors++; $lines += ('{0}: {1}' -f $i,$_.Exception.Message) }
        }
        $measure = if ($times.Count -gt 0) { $times | Measure-Object -Average -Minimum -Maximum } else { $null }
        $loss = 100 - 25*$times.Count
        $summary = "Destino: $Target | Respuestas: $($times.Count)/4"
        if ($errors -eq 0) { $summary += " | Pérdida observada: $loss%" } else { $summary += " | Errores de ejecución: $errors" }
        if ($null -ne $measure) { $summary += (' | min/media/max: {0}/{1:N1}/{2} ms' -f $measure.Minimum,$measure.Average,$measure.Maximum) }
        $evidence = $summary + [Environment]::NewLine + ($lines -join [Environment]::NewLine)
        if ($times.Count -eq 4) { Card 'Conectividad' $Title ok 'Cuatro respuestas ICMP; no demuestra que todos los servicios funcionen.' $evidence }
        elseif ($times.Count -gt 0) { Card 'Conectividad' $Title warn 'Respuesta parcial; revisa pérdida y latencia.' $evidence }
        else { Card 'Conectividad' $Title warn 'No respondió ICMP o hubo un error. Puede estar filtrado por el destino.' $evidence }
    } finally { $p.Dispose() }
}
function Read-NetworkCollection([scriptblock]$Query) {
    try { [pscustomobject]@{ Rows=@(& $Query); Available=$true; Error='' } }
    catch { [pscustomobject]@{ Rows=@(); Available=$false; Error=$_.Exception.Message } }
}
function Mask4([int]$Prefix) {
    if ($Prefix -lt 0 -or $Prefix -gt 32) { return 'N/D' }
    $parts = @()
    for ($i=0; $i -lt 4; $i++) {
        $bits = [Math]::Max(0,[Math]::Min(8,$Prefix-8*$i))
        $parts += [int](256-[Math]::Pow(2,(8-$bits)))
    }
    $parts -join '.'
}
function IPv4Only([object[]]$Values) {
    foreach ($value in $Values) {
        $parsed = $null
        if ([System.Net.IPAddress]::TryParse([string]$value,[ref]$parsed) -and $parsed.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { $parsed.IPAddressToString }
    }
}
function Join-Items([object[]]$Values,[string]$Empty='Sin asignar') {
    $items = @($Values | Where-Object { $null -ne $_ -and [string]$_ -ne '' } | Select-Object -Unique)
    if ($items.Count -eq 0) { return (Html $Empty) }
    (@($items | ForEach-Object { Html $_ }) -join '<br>')
}
function Device-Overview {
    $osName='Windows'; $hwName='N/D'; $uptime='N/D'
    try {
        $o=Get-CimInstance Win32_OperatingSystem -Property Caption,Version,BuildNumber,LastBootUpTime
        $osName="$($o.Caption) · $($o.BuildNumber)"
        if ($o.LastBootUpTime) { $up=(Get-Date)-$o.LastBootUpTime; $uptime=('{0} d · {1} h' -f [int]$up.Days,[int]$up.Hours) }
    } catch { }
    try {
        $hw=Get-CimInstance Win32_ComputerSystem -Property Manufacturer,Model
        $hwName=("$($hw.Manufacturer) $($hw.Model)").Trim()
        if (-not $hwName) {$hwName='N/D'}
    } catch { }
    $ad=Read-NetworkCollection { Get-NetAdapter }
    $ip=Read-NetworkCollection { Get-NetIPAddress -AddressFamily IPv4 }
    $rt=Read-NetworkCollection { Get-NetRoute -AddressFamily IPv4 }
    $dn=Read-NetworkCollection { Get-DnsClientServerAddress -AddressFamily IPv4 }
    $it=Read-NetworkCollection { Get-NetIPInterface -AddressFamily IPv4 }
    $lease=Read-NetworkCollection { Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' -Property InterfaceIndex,DHCPEnabled,DHCPServer,DHCPLeaseObtained,DHCPLeaseExpires }
    $idx=@(@($ad.Rows | ForEach-Object {$_.ifIndex}) + @($ip.Rows | Where-Object {$_.IPAddress -notlike '127.*'} | ForEach-Object {$_.InterfaceIndex}) | Sort-Object -Unique)
    $rows=New-Object System.Collections.Generic.List[string]
    foreach ($i in $idx) {
        $a=$ad.Rows | Where-Object {$_.ifIndex -eq $i} | Select-Object -First 1
        $int=$it.Rows | Where-Object {$_.InterfaceIndex -eq $i} | Select-Object -First 1
        $ips=@($ip.Rows | Where-Object {$_.InterfaceIndex -eq $i -and $_.IPAddress -notlike '127.*'})
        $routes=@($rt.Rows | Where-Object {$_.InterfaceIndex -eq $i -and $_.DestinationPrefix -eq '0.0.0.0/0' -and $_.NextHop -ne '0.0.0.0'} | Sort-Object RouteMetric)
        $con=$lease.Rows | Where-Object {$_.InterfaceIndex -eq $i} | Select-Object -First 1
        $dns=@(IPv4Only @($dn.Rows | Where-Object {$_.InterfaceIndex -eq $i} | ForEach-Object {$_.ServerAddresses}))
        $name='Interfaz '+$i; $desc=''; $mac='N/D'; $state='N/D'; $speed='N/D'; $dhcp='N/D'; $mtu='N/D'; $cls=''
        if ($null -ne $a) {
            $name=$a.Name; $desc=$a.InterfaceDescription
            if ($a.MacAddress) {$mac=$a.MacAddress}
            $state=[string]$a.Status
            if ($a.LinkSpeed) {$speed=[string]$a.LinkSpeed}
            if ($state -eq 'Up') {$cls='up';$state='Conectado'} elseif ($state -eq 'Disconnected') {$cls='down';$state='Desconectado'} elseif ($state -eq 'Disabled') {$state='Deshabilitado'}
        } elseif ($null -ne $int) { $name=$int.InterfaceAlias; $state=[string]$int.ConnectionState }
        if ($null -ne $int) {
            $dhcp=switch ([string]$int.Dhcp) {'Enabled' {'DHCP'} 'Disabled' {'No DHCP'} default { [string]$int.Dhcp }}
            $mtu=[string]$int.NlMtu
        }
        $leaseText=''
        if ($null -ne $con -and $con.DHCPEnabled) {
            $leaseServer=@(IPv4Only @($con.DHCPServer))
            if ($leaseServer.Count -gt 0) { $leaseText='Servidor: '+($leaseServer -join ', ') }
            if ($con.DHCPLeaseExpires) { $leaseText += ' · Vence: '+([string]$con.DHCPLeaseExpires) }
        }
        $ipParts=@($ips | ForEach-Object { '{0}/{1} · {2}' -f $_.IPAddress,$_.PrefixLength,(Mask4 $_.PrefixLength) })
        $ipHtml=Join-Items $ipParts $(if ($ip.Available) {'Sin IPv4'} else {'N/D'})
        $gwHtml=Join-Items @($routes | ForEach-Object {$_.NextHop}) $(if ($rt.Available) {'Sin gateway'} else {'N/D'})
        $dnsHtml=Join-Items $dns $(if ($dn.Available) {'Sin DNS IPv4'} else {'N/D'})
        $rows.Add(('<tr><td><b>{0}</b><small>{1}</small></td><td><b class="{2}">{3}</b><small>{4}</small></td><td>{5}</td><td>{6}</td><td>{7}</td><td>{8}</td><td>{9}<small>MTU: {10}</small><small>{11}</small></td></tr>' -f (Html $name),(Html $desc),$cls,(Html $state),(Html $speed),(Html $mac),$ipHtml,$gwHtml,$dnsHtml,(Html $dhcp),(Html $mtu),(Html $leaseText)))
    }
    if ($rows.Count -eq 0) { $rows.Add('<tr><td colspan="7">No hay adaptadores disponibles para la lectura.</td></tr>') }
    $errors=@($ad,$ip,$rt,$dn,$it | Where-Object {-not $_.Available})
    $note='Una fila por interfaz. N/D indica datos no disponibles; no implica un fallo.'
    if ($errors.Count -gt 0) { $note += ' Algunas lecturas no pudieron completarse.' }
    @"
<section class="device-panel"><div class="eyebrow">01 / IDENTIFICACIÓN</div><h2>Ficha técnica del equipo</h2><div class="device-facts">
<div class="device-fact"><small>Hostname</small><strong>$(Html $env:COMPUTERNAME)</strong></div><div class="device-fact"><small>Sistema operativo</small><strong>$(Html $osName)</strong></div><div class="device-fact"><small>Fabricante / modelo</small><strong>$(Html $hwName)</strong></div><div class="device-fact"><small>Tiempo encendido</small><strong>$(Html $uptime)</strong></div>
</div><div class="iface-scroll"><table class="iface-table"><thead><tr><th>Adaptador</th><th>Estado / velocidad</th><th>MAC</th><th>IPv4 / máscara</th><th>Gateway</th><th>DNS</th><th>DHCP / MTU</th></tr></thead><tbody>$($rows -join [Environment]::NewLine)</tbody></table></div><p class="device-note">$(Html $note)</p></section>
"@
}

Write-Host "NetPulse | modo $Modo"
try { $overview = Device-Overview } catch { $overview = '<section class="device-panel"><h2>Ficha técnica del equipo</h2><p>'+ (Html $env:COMPUTERNAME) +' · No se pudo obtener la ficha completa: '+ (Html $_.Exception.Message) +'</p></section>' }
Inspect 'Equipo' 'Sistema y contexto' 'Nombre, versión y hora local de ejecución.' {
    $os = Get-CimInstance Win32_OperatingSystem -Property Caption,Version,BuildNumber
    [pscustomobject]@{ Equipo=$env:COMPUTERNAME; Sistema=$os.Caption; Version=$os.Version; Build=$os.BuildNumber; Hora=(Get-Date -Format o) }
}
try {
    $adapters = @(Get-NetAdapter)
    $raw = ($adapters | Select-Object Name,InterfaceDescription,Status,LinkSpeed,MacAddress,ifIndex | Format-Table -AutoSize | Out-String -Width 180).Trim()
    if (@($adapters | Where-Object Status -eq 'Up').Count -gt 0) {
        Card 'Adaptadores' 'Estado de interfaces' ok 'Al menos una interfaz está activa; no garantiza conectividad ni indica que sea física.' $raw
    } else { Card 'Adaptadores' 'Estado de interfaces' warn 'Ninguna de las interfaces consultadas está Up. Revisa cable, Wi-Fi y adaptador.' $raw }
} catch { Card 'Adaptadores' 'Estado de interfaces' info 'No se pudo consultar la lista de adaptadores.' $_.Exception.Message }
Inspect 'Adaptadores' 'Contadores de errores y descartes' 'Contadores acumulados de recepción y envío; no son una tasa instantánea.' {
    Get-NetAdapterStatistics | Select-Object Name,ReceivedBytes,SentBytes,ReceivedDiscardedPackets,OutboundDiscardedPackets,ReceivedPacketErrors,OutboundPacketErrors | Format-Table -AutoSize
}
Inspect 'Adaptadores' 'Asociación Wi-Fi' 'Interfaz, SSID, canal, señal y velocidad si Windows autoriza la lectura. No se muestran claves Wi-Fi.' {
    $raw = & netsh.exe wlan show interfaces 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($raw | Out-String) }
    $raw
}
Inspect 'Direccionamiento' 'IPv4 y prefijos' 'Direcciones asignadas localmente; comprueba APIPA 169.254.x.x si esperabas DHCP.' {
    Get-NetIPAddress -AddressFamily IPv4 | Select-Object InterfaceAlias,AddressFamily,IPAddress,PrefixLength,PrefixOrigin,AddressState | Format-Table -AutoSize
}
try {
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object {$_.IPAddress -ne '127.0.0.1'})
    $linklocal = @($ips | Where-Object {$_.IPAddress -like '169.254.*'})
    $valid = @($ips | Where-Object {$_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*'})
    $raw = ($ips | Select-Object InterfaceAlias,IPAddress,PrefixOrigin,AddressState | Format-Table -AutoSize | Out-String)
    if ($linklocal.Count -gt 0) { Card 'Direccionamiento' 'Asignación IPv4' warn 'Hay una dirección APIPA 169.254/16. Si esperabas DHCP, revisa servidor, cable y VLAN.' $raw }
    elseif ($valid.Count -gt 0) { Card 'Direccionamiento' 'Asignación IPv4' ok 'Existe al menos una IPv4 preferida; no confirma que DHCP ni Internet funcionen.' $raw }
    else { Card 'Direccionamiento' 'Asignación IPv4' warn 'No aparece una IPv4 preferida; comprueba el direccionamiento.' $raw }
} catch { Card 'Direccionamiento' 'Asignación IPv4' info 'No se pudo verificar la asignación IPv4.' $_.Exception.Message }
Inspect 'Direccionamiento' 'DHCP y MTU' 'Configuración de cada interfaz. Dhcp Enabled indica configuración, no prueba de una concesión válida.' {
    Get-NetIPInterface -AddressFamily IPv4 | Select-Object InterfaceAlias,AddressFamily,ConnectionState,Dhcp,NlMtu,InterfaceMetric | Format-Table -AutoSize
}
Inspect 'Direccionamiento' 'Gateway, rutas y métricas' 'Rutas configuradas. No se deduce cuál se usará sin considerar destino y métricas.' {
    Get-NetRoute -AddressFamily IPv4 | Sort-Object AddressFamily,RouteMetric | Select-Object InterfaceAlias,AddressFamily,DestinationPrefix,NextHop,RouteMetric | Format-Table -AutoSize
}
Inspect 'DNS' 'Servidores DNS' 'DNS por interfaz; no implica que respondan.' {
    Get-DnsClientServerAddress -AddressFamily IPv4 | Select-Object InterfaceAlias,AddressFamily,@{N='ServerAddresses';E={$_.ServerAddresses -join ', '}} | Format-Table -AutoSize
}
if ($Modo -ne 'Offline') {
    try {
        $routes = @(Get-NetRoute -AddressFamily IPv4 | Where-Object DestinationPrefix -eq '0.0.0.0/0')
        $gateways = @($routes | Where-Object {$_.NextHop -ne '0.0.0.0'} | Sort-Object RouteMetric | Select-Object -ExpandProperty NextHop -Unique -First 3)
        if ($gateways.Count -eq 0) { Card 'Conectividad' 'Gateway IPv4' warn 'No se ve una puerta de enlace IPv4 explícita. Puede tratarse de una red aislada o enlace punto a punto.' 'Sin gateway IPv4' }
        foreach ($g in $gateways) { Ping-Test "Gateway $g" $g }
    } catch { Card 'Conectividad' 'Gateway IPv4' info 'No se pudo leer o probar la puerta de enlace.' $_.Exception.Message }
} else { Card 'Conectividad' 'Gateway IPv4' info 'No ejecutado: modo Offline sin sondas.' '' }
if ($Modo -eq 'Internet') {
    Ping-Test 'Conectividad pública · Cloudflare' '1.1.1.1'
    Ping-Test 'Conectividad pública · Google DNS' '8.8.8.8'
    try {
        $systemAnswer = @(Resolve-DnsName -Name 'www.google.com' -Type A -QuickTimeout -ErrorAction Stop)
        $resolved = @(IPv4Only @($systemAnswer | Where-Object {$_.Type -eq 'A'} | Select-Object -ExpandProperty IPAddress))
        if ($resolved.Count -eq 0) { throw 'No se devolvieron direcciones IPv4' }
        Card 'DNS' 'Resolución del sistema · www.google.com' ok 'Windows devuelve direcciones; puede usar caché de DNS o el archivo hosts.' ($resolved -join ', ')
        Ping-Test 'Ping a www.google.com' $resolved[0]
    } catch { Card 'DNS' 'Resolución del sistema · www.google.com' fail 'El cliente DNS no devolvió una respuesta IPv4 positiva. Revisa DNS y conectividad.' ($_.Exception.GetBaseException().Message) }
    try {
        $active = @(Get-NetIPInterface -AddressFamily IPv4 | Where-Object ConnectionState -eq 'Connected' | Select-Object -ExpandProperty InterfaceIndex -Unique)
        $servers = @(IPv4Only @((Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object {$active -contains $_.InterfaceIndex} | ForEach-Object {$_.ServerAddresses})) | Select-Object -Unique -First 3)
        if ($servers.Count -eq 0) { Card 'DNS' 'Consulta a servidores configurados' info 'No se identificaron resolutores en interfaces conectadas.' '' }
        foreach ($server in $servers) {
            try {
                $answer = @(Resolve-DnsName -Name 'www.google.com' -Type A -Server $server -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop)
                $addresses = @($answer | Where-Object {$_.Type -eq 'A'} | Select-Object -ExpandProperty IPAddress)
                $raw = $answer | Format-Table Name,Type,IPAddress,NameHost,TTL -AutoSize | Out-String -Width 180
                if ($addresses.Count -gt 0) { Card 'DNS' "Consulta DNS · $server" ok 'El servidor consultado devuelve una respuesta A.' $raw }
                else { Card 'DNS' "Consulta DNS · $server" warn 'Hay respuesta DNS, pero no se obtuvo un registro A.' $raw }
            } catch { Card 'DNS' "Consulta DNS · $server" fail 'La consulta directa al servidor no se completó. Comprueba el mensaje exacto; puede haber filtrado, timeout o error DNS.' ("Servidor: $server | Nombre: www.google.com" + [Environment]::NewLine + $_.Exception.Message + [Environment]::NewLine + $_.FullyQualifiedErrorId) }
        }
    } catch { Card 'DNS' 'Consulta a servidores configurados' info 'No se pudieron consultar los servidores configurados.' $_.Exception.Message }
    try {
        # Solo el destino público indicado; sin DNS inverso, con tope de saltos.
        $raw = & tracert.exe -4 -d -h 10 -w 700 8.8.8.8 2>&1 | Out-String
        Card 'Ruta' 'Ruta hacia Google DNS' info 'Hasta 10 saltos. Los asteriscos indican ausencia de respuesta, no necesariamente caída.' $raw
    } catch { Card 'Ruta' 'Ruta hacia Google DNS' info 'Trazado no disponible.' $_.Exception.Message }
} else { Card 'Internet' 'Pruebas públicas' info 'Pruebas públicas no incluidas en el modo elegido.' 'No ejecutadas.' }
$label = @{Local='LOCAL · gateway';Offline='OFFLINE · sin sondas';Internet='INTERNET · salida opcional'}[$Modo]
$style = @'
:root{color-scheme:dark;--bg:#08111f;--panel:#111f32;--line:#26394f;--muted:#9bb0c6;--ink:#edf5ff;--green:#51dfad;--amber:#f7c665;--red:#ff8292;--blue:#8ebeff}
*{box-sizing:border-box}body{margin:0;background:radial-gradient(ellipse at 15% 0%,#17334e 0%,var(--bg) 46%);color:var(--ink);font:15px/1.55 system-ui,Segoe UI,sans-serif}
main{max-width:1280px;padding:32px 28px 60px;margin:auto}header{display:flex;justify-content:space-between;gap:24px;align-items:flex-start;padding:12px 0 24px}h1{font-size:clamp(28px,4vw,48px);letter-spacing:-.05em;line-height:1.04;margin:10px 0}h2{font-size:20px;margin-top:30px}small,.muted{color:var(--muted)}.eyebrow{font-size:12px;letter-spacing:.18em;color:var(--green);font-weight:750}.pill{padding:8px 13px;border:1px solid var(--line);border-radius:100px;background:#14283d;color:var(--blue);font-size:12px;font-weight:700;white-space:nowrap}.notice{border:1px solid #335378;background:#132840;padding:16px 20px;border-radius:16px;margin-bottom:24px}.summary{display:grid;grid-template-columns:repeat(4,1fr);gap:12px}.metric{border:1px solid var(--line);background:var(--panel);padding:16px;border-radius:16px}.metric strong{display:block;font-size:30px}.ok{color:var(--green)}.warn{color:var(--amber)}.fail{color:var(--red)}.info{color:var(--blue)}.checks{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:13px}.check{padding:18px;border:1px solid var(--line);background:var(--panel);border-radius:16px;min-width:0}.check h3{margin:6px 0 9px;font-size:18px}.check p{margin:8px 0;color:#d0dfed}.status{font-size:11px;font-weight:800;letter-spacing:.09em;text-transform:uppercase}.phase{font-size:11px;text-transform:uppercase;letter-spacing:.12em;color:var(--muted);float:right}details{margin-top:12px;border-top:1px solid var(--line);padding-top:12px}summary{cursor:pointer;color:var(--blue);font-weight:650}pre{white-space:pre-wrap;overflow-wrap:anywhere;max-height:360px;overflow:auto;background:#091320;padding:13px;border-radius:9px;color:#c9dcf1;font:12px/1.55 Consolas,monospace}footer{margin-top:30px;padding:16px 0;border-top:1px solid var(--line);color:var(--muted);font-size:12px}.actions{display:flex;gap:8px;flex-wrap:wrap;margin:20px 0}button{background:#1b334d;border:1px solid #35516c;border-radius:10px;padding:9px 14px;color:var(--ink);font:inherit;cursor:pointer}button:focus{outline:2px solid var(--blue)}@media(max-width:720px){main{padding:20px 14px}.checks{grid-template-columns:1fr}.summary{grid-template-columns:repeat(2,1fr)}header{display:block}.pill{display:inline-block;margin-top:10px}}@media print{body{background:white;color:#111;--ink:#111;--panel:white;--line:#bbb;--muted:#444;--blue:#164886}.check p,pre{color:#222}pre{background:#f3f5f7;max-height:none}.actions{display:none}.check{break-inside:avoid}.notice{background:#eee}.ok{color:#087848}.warn{color:#965d00}.fail{color:#a41425}.info{color:#184e96}}
.sectionhead{display:flex;align-items:end;justify-content:space-between;gap:14px;margin-top:30px}.sectionhead h2{margin:4px 0 12px}.sectionhead small{margin-bottom:13px}.flow{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:18px;margin:6px 0 20px}.node{position:relative;display:grid;justify-items:center;gap:6px;text-align:center;padding:18px 8px 13px;border:1px solid currentColor;background:#102239;min-height:145px;border-radius:16px}.node:not(:last-child):after{content:'›';position:absolute;right:-16px;top:50%;font-size:23px;color:#57728c;transform:translateY(-50%)}.node-icon{font-size:31px;line-height:1}.node strong{font-size:17px;color:var(--ink)}.node small{font-size:11px}.node-status{font-size:10px;font-weight:800;letter-spacing:.07em;margin-top:4px}.triage{padding:16px 20px;border:1px solid var(--line);background:#102036;border-radius:15px;margin-bottom:24px}.triage h3{margin:0 0 8px;font-size:15px}.triage #issues{display:flex;gap:8px;flex-wrap:wrap;color:var(--muted)}.issue{display:inline-block;border:1px solid currentColor;border-radius:8px;padding:5px 10px;text-decoration:none}.checks{display:block}.phasegroup{margin:20px 0}.phasegroup>h3{margin:0 0 10px;font-size:14px;color:var(--muted);letter-spacing:.1em;text-transform:uppercase}.groupgrid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}.check{padding:15px}.check h3{font-size:16px}.check .phase{display:none}.check p{font-size:13px}.check .status{font-size:10px}.selected{background:#345774;border-color:var(--blue)}.flash{outline:2px solid var(--blue)}[hidden]{display:none!important}.metric strong{font-size:28px}.actions{margin-top:24px}.checks .check pre{max-height:300px}@media(max-width:1000px){.groupgrid{grid-template-columns:repeat(2,minmax(0,1fr))}}@media(max-width:740px){.flow{grid-template-columns:1fr 1fr}.node:not(:last-child):after{display:none}.groupgrid{grid-template-columns:1fr}.sectionhead{display:block}}@media print{.flow{gap:6px}.node{background:white;min-height:100px}.node strong{color:#111}.triage{background:#f2f2f2}.groupgrid{grid-template-columns:1fr 1fr}}
.device-panel{background:linear-gradient(130deg,#162b42,#101e30);border:1px solid #33516b;border-radius:20px;padding:20px;margin:0 0 24px}.device-panel h2{margin:4px 0 16px;font-size:23px}.device-facts{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px;margin-bottom:16px}.device-fact{background:#0d1a2a;border:1px solid #29415b;border-radius:12px;padding:11px 13px;overflow-wrap:anywhere;min-width:0}.device-fact small{display:block;color:var(--muted);font-size:11px;text-transform:uppercase;letter-spacing:.08em}.device-fact strong{display:block;margin-top:3px;font-size:14px}.device-fact:first-child strong{font-size:18px;color:var(--blue)}.iface-scroll{overflow:auto;border:1px solid #29415b;border-radius:12px}.iface-table{width:100%;border-collapse:collapse;font-size:13px;text-align:left}.iface-table th{color:#99b2ce;background:#0d1b2b;white-space:nowrap;font-size:11px;text-transform:uppercase;letter-spacing:.05em;padding:11px 12px}.iface-table td{padding:10px 12px;vertical-align:top;border-top:1px solid #293d51;overflow-wrap:anywhere}.iface-table tr:hover td{background:#1b3249}.iface-table td:first-child{min-width:150px}.iface-table td:nth-child(3){font-family:Consolas,monospace;white-space:nowrap}.iface-table td:nth-child(4){min-width:155px}.iface-table td:nth-child(5),.iface-table td:nth-child(6){min-width:110px}.iface-table td small{display:block;color:var(--muted);font-size:11px}.iface-table td .up{color:var(--green)}.iface-table td .down{color:var(--amber)}.device-note{font-size:12px;color:var(--muted);margin:10px 0 0}.iface-table td .mono{font-family:Consolas,monospace;white-space:nowrap}@media(max-width:850px){.device-facts{grid-template-columns:repeat(2,minmax(0,1fr))}}@media print{.device-panel,.device-fact,.iface-table th{background:white;color:#111}.device-fact strong,.device-fact:first-child strong{color:#111}.iface-scroll{overflow:visible}.iface-table{font-size:9px}.iface-table td,.iface-table th{padding:4px;white-space:normal!important;min-width:0!important}}
'@
$controls = @'
<div class="actions"><button id="filter-all" class="selected">Todas</button><button id="filter-issues">Solo incidencias</button><button onclick="for(const d of document.querySelectorAll('details'))d.open=true">Abrir evidencias</button><button onclick="for(const d of document.querySelectorAll('details'))d.open=false">Cerrar evidencias</button><button onclick="window.print()">Imprimir / PDF</button></div>
'@
$body = @"
<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'"><title>NetPulse</title><style>$style</style><main><header><div><div class="eyebrow">NETPULSE / TELECOM OPERATIONS</div><h1>Diagnóstico de red</h1><small>$(Html $env:COMPUTERNAME) · $(Html (Get-Date -Format o))</small></div><span class="pill">$(Html $label)</span></header>

$overview
<section class="summary"><div class="metric"><small>Pruebas correctas</small><strong class="ok">$($Count.ok)</strong></div><div class="metric"><small>Requieren revisión</small><strong class="warn">$($Count.warn)</strong></div><div class="metric"><small>Pruebas fallidas</small><strong class="fail">$($Count.fail)</strong></div><div class="metric"><small>Datos / no verificadas</small><strong class="info">$($Count.info)</strong></div></section>
<div class="sectionhead"><div><div class="eyebrow">02 / CONECTIVIDAD</div><h2>Mapa de diagnóstico</h2></div><small>Selecciona una fase para consultar las pruebas</small></div>
<nav id="flow" class="flow" aria-label="Fases del diagnóstico"></nav>
<div class="triage" id="triage"><h3>Prioridad de soporte</h3><div id="issues"></div></div>
$controls<h2>Detalle de comprobaciones</h2><section class="checks">
$($Cards -join [Environment]::NewLine)
</section><footer>NetPulse 1.2.2 · Informe técnico de conectividad · Resultados de la ejecución indicada.</footer></main><script>
(function(){
const cards=Array.from(document.querySelectorAll('.check')); cards.forEach((card,i)=>card.id='check-'+(i+1));
const phase=c=>c.querySelector('.phase').textContent;
const title=c=>c.querySelector('h3').textContent;
const kind=c=>c.dataset.state;
const stages=[
 {name:'Interfaz',icon:'▰',desc:'Ethernet y Wi-Fi',test:c=>phase(c)==='Adaptadores'},
 {name:'Dirección IP',icon:'◈',desc:'IP, DHCP y rutas',test:c=>phase(c)==='Direccionamiento'},
 {name:'Gateway',icon:'⇄',desc:'Acceso a la red',test:c=>phase(c)==='Conectividad'&&/(gateway|puerta de enlace)/i.test(title(c))},
 {name:'DNS',icon:'◎',desc:'Resolución de nombres',test:c=>phase(c)==='DNS'},
 {name:'Internet',icon:'◉',desc:'Latencia y recorrido',test:c=>(phase(c)==='Conectividad'&&!/(gateway|puerta de enlace)/i.test(title(c)))||phase(c)==='Internet'||phase(c)==='Ruta'}
];
const labels={ok:'CORRECTO',warn:'REVISAR',fail:'FALLO',info:'DATOS / N.D.'};const rank={fail:0,warn:1,ok:2,info:3};
function sorted(a){return a.slice().sort((x,y)=>rank[kind(x)]-rank[kind(y)])}
const flow=document.getElementById('flow');
for(const stage of stages){
 const found=sorted(cards.filter(stage.test));const state=found.length?kind(found[0]):'info';
 const b=document.createElement('button');b.className='node '+state;
 const symbol=document.createElement('span');symbol.className='node-icon';symbol.textContent=stage.icon;
 const t=document.createElement('strong');t.textContent=stage.name;
 const d=document.createElement('small');d.textContent=stage.desc;
 const tag=document.createElement('span');tag.className='node-status';tag.textContent=labels[state];
 b.title=found.map(c=>labels[kind(c)]+': '+title(c)).join(' | ');b.append(symbol,t,d,tag);
 b.onclick=()=>{showAll();if(found.length){found[0].scrollIntoView({behavior:'smooth',block:'center'});found[0].querySelector('details').open=true;found[0].classList.add('flash');setTimeout(()=>found[0].classList.remove('flash'),1200);}};
 flow.append(b);
}
const issues=sorted(cards.filter(c=>['warn','fail'].includes(kind(c))));
const target=document.getElementById('issues');
if(!issues.length){target.textContent='No hay avisos en las comprobaciones realizadas. Revisa las pruebas no ejecutadas para conocer el alcance.';}
else for(const c of issues){
 const link=document.createElement('a');link.href='#'+c.id;link.className='issue '+kind(c);link.textContent=title(c);link.onclick=()=>{showAll();c.querySelector('details').open=true;};target.append(link);
}
const grid=document.querySelector('.checks');
const groups=new Map();
for(const card of cards){const name=phase(card);if(!groups.has(name)){const g=document.createElement('section');g.className='phasegroup';const h=document.createElement('h3');h.textContent=name;const list=document.createElement('div');list.className='groupgrid';g.append(h,list);grid.append(g);groups.set(name,{g,list});}groups.get(name).list.append(card);}
function showAll(){for(const c of cards)c.hidden=false;for(const {g} of groups.values())g.hidden=false;document.getElementById('filter-all').classList.add('selected');document.getElementById('filter-issues').classList.remove('selected');}
document.getElementById('filter-all').onclick=showAll;
document.getElementById('filter-issues').onclick=()=>{for(const c of cards)c.hidden=!['warn','fail'].includes(kind(c));for(const {g,list} of groups.values())g.hidden=!Array.from(list.children).some(c=>!c.hidden);document.getElementById('filter-all').classList.remove('selected');document.getElementById('filter-issues').classList.add('selected');};
})();
</script></html>
"@
[void](New-Item -ItemType Directory -Path $Salida -Force)
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$tag = ([guid]::NewGuid().ToString('N')).Substring(0,6)
$safeHost = ($env:COMPUTERNAME -replace '[^A-Za-z0-9._-]','_')
if ([string]::IsNullOrWhiteSpace($safeHost)) { $safeHost = 'HOST' }
if ($safeHost.Length -gt 80) { $safeHost = $safeHost.Substring(0,80) }
$report = Join-Path (Get-Item -LiteralPath $Salida).FullName "NetPulse-$safeHost-$stamp-$tag.html"
[System.IO.File]::WriteAllText($report,$body,(New-Object System.Text.UTF8Encoding($false)))
Write-Host "Informe creado: $report" -ForegroundColor Cyan
