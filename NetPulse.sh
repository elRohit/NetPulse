#!/usr/bin/env bash
# NetPulse 1.2.2 | Solo lectura | Debian / Arch y otros Linux
set -u
umask 077
export LC_ALL=C
mode=local
scriptdir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
outdir="$scriptdir/Informes"
while (($#)); do
  case "$1" in
    --offline) mode=offline;;
    --internet) mode=internet;;
    --output) shift; [[ $# -gt 0 ]] || { echo "Falta la carpeta de salida"; exit 2; }; outdir="$1";;
    --help|-h) echo "Uso: bash NetPulse.sh [--offline|--internet] [--output CARPETA]"; exit 0;;
    *) echo "Opción desconocida: $1"; exit 2;;
  esac
  shift
done
mkdir -p -- "$outdir" || exit 1
safehost=$(hostname 2>/dev/null | sed 's/[^A-Za-z0-9._-]/_/g' | head -c 80)
safehost="${safehost:-HOST}"
report=$(mktemp "$outdir/NetPulse-$safehost-$(date +%Y%m%d-%H%M%S)-XXXXXX.html") || exit 1
cards=$(mktemp) || exit 1
trap 'rm -f -- "$cards"' EXIT
ok=0; warn=0; fail=0; info=0; seqid=0
escape() { printf '%s' "$1" | sed -e 's/\&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
card() {
 local phase="$1" title="$2" state="$3" desc="$4" evidence="$5" badge
 case "$state" in
  ok) ((ok+=1)); badge="Correcto";;
  warn) ((warn+=1)); badge="Revisar";;
  fail) ((fail+=1)); badge="Prueba fallida";;
  *) state=info; ((info+=1)); badge="Información / no verificado";;
 esac
 ((seqid+=1))
 printf '[%02d] %s: %s\n' "$seqid" "$title" "$badge"
 printf '<article class="check" data-state="%s"><span class="status %s">%s</span><span class="phase">%s</span><h3>%s</h3><p>%s</p><details><summary>Evidencia técnica</summary><pre>%s</pre></details></article>\n' "$state" "$state" "$(escape "$badge")" "$(escape "$phase")" "$(escape "$title")" "$(escape "$desc")" "$(escape "$evidence")" >> "$cards"
}
has(){ command -v "$1" >/dev/null 2>&1; }
bounded(){ if has timeout; then timeout 8 "$@"; else return 127; fi; }
inspect() {
 local phase="$1" title="$2" desc="$3"; shift 3
 local data
 if ! has "$1"; then card "$phase" "$title" info "Herramienta no disponible; no se instala nada." "$1"; return; fi
 data=$(bounded "$@" 2>&1); local rc=$?
 if ((rc==0)); then card "$phase" "$title" info "$desc" "${data:-Sin datos}"; else card "$phase" "$title" info "No se pudo completar la lectura (código $rc). No equivale a avería." "$data"; fi
}
ping_test(){
 local title="$1" host="$2"; shift 2
 local data rc
 if ! has ping || ! has timeout; then card "Conectividad" "$title" info "Ping no disponible sin dependencias." "$host"; return; fi
 data=$(timeout 12 ping -n -c 4 -W 1 "$@" "$host" 2>&1); rc=$?
 if ((rc==0)) && [[ "$data" == *" 0% packet loss"* ]]; then
  card "Conectividad" "$title" ok "Responde sin pérdida en esta muestra de cuatro paquetes." "$data"
 elif ((rc==0)); then card "Conectividad" "$title" warn "Hay respuesta, pero puede haber pérdida. Consulta los datos." "$data"
 else card "Conectividad" "$title" warn "Sin respuesta ICMP o prueba no disponible; puede estar filtrada." "$data"; fi
}
mask4() {
 local n="$1" i bits octet result=""
 [[ "$n" =~ ^[0-9]+$ ]] && (( n<=32 )) || { printf 'N/D'; return; }
 for ((i=0;i<4;i++)); do
  bits=$((n-8*i)); ((bits<0)) && bits=0; ((bits>8)) && bits=8
  octet=$((256-(1<<(8-bits))))
  result+="${result:+.}$octet"
 done
 printf '%s' "$result"
}
ipv4_only() { awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) print $i}' | awk '!seen[$0]++'; }
lines_html() {
 local value="$1" fallback="$2" line result=""
 [[ -n "$value" ]] || { escape "$fallback"; return; }
 while IFS= read -r line; do [[ -z "$line" ]] || result+="${result:+<br>}$(escape "$line")"; done <<< "$value"
 printf '%s' "$result"
}
device_overview() {
 local sysname model manufacturer up raw_links="" raw_addr="" raw_route="" ip_ok=0 route_ok=0 link_ok=0
 sysname=$(if [[ -r /etc/os-release ]]; then sed -n 's/^PRETTY_NAME=//p' /etc/os-release | head -n 1 | sed 's/^"//;s/"$//'; fi)
 sysname="${sysname:-Linux} · $(uname -r)"
 manufacturer=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || true)
 model=$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)
 model="${manufacturer} ${model}"; [[ "$model" != " " ]] || model="N/D"
 up=$(awk '{d=int($1/86400);h=int(($1%86400)/3600);printf "%d d · %d h",d,h}' /proc/uptime 2>/dev/null || true)
 if has ip; then
  raw_links=$(bounded ip -brief link 2>/dev/null) && link_ok=1
  raw_addr=$(bounded ip -brief -4 address 2>/dev/null) && ip_ok=1
  raw_route=$(bounded ip -4 route show default 2>/dev/null) && route_ok=1
 fi
 local global_dns
 global_dns=$(awk '$1=="nameserver"{print $2}' /etc/resolv.conf 2>/dev/null | ipv4_only)
 printf '<section class="device-panel"><div class="eyebrow">01 / IDENTIFICACIÓN</div><h2>Ficha técnica del equipo</h2><div class="device-facts">'
 printf '<div class="device-fact"><small>Hostname</small><strong>%s</strong></div><div class="device-fact"><small>Sistema operativo</small><strong>%s</strong></div><div class="device-fact"><small>Fabricante / modelo</small><strong>%s</strong></div><div class="device-fact"><small>Tiempo encendido</small><strong>%s</strong></div></div>' "$(escape "$(hostname)")" "$(escape "$sysname")" "$(escape "$model")" "$(escape "${up:-N/D}")"
 printf '<div class="iface-scroll"><table class="iface-table"><thead><tr><th>Adaptador</th><th>Estado / velocidad</th><th>MAC</th><th>IPv4 / máscara</th><th>Gateway</th><th>DNS</th><th>DHCP / MTU</th></tr></thead><tbody>'
 local names="" nic path iface state cls speed mac ipdata iprow ipv4 prefix gw dns dhcp mtu prof met lease rowcount=0 ip_fallback gw_fallback
 if ((link_ok)); then names=$(printf '%s\n' "$raw_links" | awk 'NF{split($1,a,"@"); if(a[1]!="lo") print a[1]}'); else
  for path in /sys/class/net/*; do [[ -e "$path" && "${path##*/}" != "lo" ]] && names+="${path##*/}"$'\n'; done
 fi
 while IFS= read -r iface; do
  [[ -n "$iface" ]] || continue
  ((rowcount+=1)); path="/sys/class/net/$iface"
  state=$(printf '%s\n' "$raw_links" | awk -v n="$iface" '{split($1,a,"@"); if(a[1]==n){print $2;exit}}')
  [[ -n "$state" ]] || state=$(cat "$path/operstate" 2>/dev/null || true)
  cls=""; case "$state" in UP|up) cls=up; state=Conectado;; DOWN|down|lowerlayerdown) cls=down; state=Desconectado;; esac
  mac=$(printf '%s\n' "$raw_links" | awk -v n="$iface" '{split($1,a,"@"); if(a[1]==n){print $3;exit}}')
  [[ "$mac" =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ ]] || mac=$(cat "$path/address" 2>/dev/null || true)
  speed=$(cat "$path/speed" 2>/dev/null || true)
  if [[ "$speed" =~ ^[0-9]+$ ]] && ((speed>0)); then speed="$speed Mbit/s"; else speed="N/D"; fi
  mtu=$(cat "$path/mtu" 2>/dev/null || true)
  ipdata=""
  while IFS= read -r iprow; do
   [[ "$iprow" == */* ]] || continue
   ipv4="${iprow%/*}"; prefix="${iprow##*/}"
   ipdata+="${ipdata:+$'\n'}$ipv4/$prefix · $(mask4 "$prefix")"
  done < <(printf '%s\n' "$raw_addr" | awk -v n="$iface" '{split($1,a,"@");if(a[1]==n) for(i=3;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/) print $i}')
  gw=$(printf '%s\n' "$raw_route" | awk -v n="$iface" '{d="";g="";for(i=1;i<NF;i++){if($i=="dev")d=$(i+1);if($i=="via")g=$(i+1)}if(d==n&&g!="")print g}' | ipv4_only)
  dns=""; dhcp="N/D"; lease=""
  if has nmcli; then
   dns=$(bounded nmcli --escape no -g IP4.DNS device show "$iface" 2>/dev/null | ipv4_only)
   prof=$(bounded nmcli --escape no -g GENERAL.CONNECTION device show "$iface" 2>/dev/null || true)
   if [[ -n "$prof" && "$prof" != "--" ]]; then
    met=$(bounded nmcli --escape no -g ipv4.method connection show "$prof" 2>/dev/null || true)
    case "$met" in auto) dhcp="Automático (DHCP)";; manual) dhcp="Estática";; disabled) dhcp="IPv4 desactivada";; link-local) dhcp="Link-local";; shared) dhcp="Compartida";; esac
   fi
   lease=$(bounded nmcli --escape no -g DHCP4.OPTION device show "$iface" 2>/dev/null | awk -F "=" '/dhcp_server_identifier/{print $2}' | ipv4_only)
   [[ -z "$lease" ]] || lease="Servidor: $lease"
  fi
  if [[ -z "$dns" ]] && has resolvectl; then dns=$(bounded resolvectl dns "$iface" 2>/dev/null | ipv4_only); fi
  ip_fallback="N/D"; ((ip_ok)) && ip_fallback="Sin IPv4"
  gw_fallback="N/D"; ((route_ok)) && gw_fallback="Sin gateway"
  printf '<tr><td><b>%s</b></td><td><b class="%s">%s</b><small>%s</small></td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s<small>MTU: %s</small><small>%s</small></td></tr>' "$(escape "$iface")" "$cls" "$(escape "${state:-N/D}")" "$(escape "$speed")" "$(escape "${mac:-N/D}")" "$(lines_html "$ipdata" "$ip_fallback")" "$(lines_html "$gw" "$gw_fallback")" "$(lines_html "$dns" "No consta por interfaz")" "$(escape "$dhcp")" "$(escape "${mtu:-N/D}")" "$(escape "$lease")"
 done <<< "$names"
 if ((rowcount==0)); then printf '<tr><td colspan="7">No hay adaptadores disponibles para la lectura.</td></tr>'; fi
 printf '</tbody></table></div><p class="device-note"><b>DNS del sistema:</b> %s · Una fila por interfaz. N/D indica que el dato no está disponible.</p></section>' "$(escape "$(printf '%s' "${global_dns:-N/D}" | paste -sd ', ' -)")"
}

echo "NetPulse | modo $mode"
os=$(if [[ -r /etc/os-release ]]; then grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release; fi)
card "Equipo" "Sistema y contexto" info "Identidad local, versión y hora de ejecución." "$(hostname) | $(uname -srmo)
$os
$(date -Is)"
if has ip; then
 links=$(bounded ip -brief link 2>&1); rc=$?
 if ((rc!=0)); then card "Adaptadores" "Estado de interfaces" info "No se pudo leer el estado." "$links"
 elif printf '%s\n' "$links" | awk '$1!="lo" && $2=="UP"{f=1} END{exit !f}'; then
  card "Adaptadores" "Estado de interfaces" ok "Al menos una interfaz no loopback figura UP; no demuestra acceso a Internet." "$links"
 else card "Adaptadores" "Estado de interfaces" warn "No se ve ninguna interfaz no loopback UP; comprueba el enlace." "$links"; fi
 inspect "Adaptadores" "Contadores de errores y descartes" "Contadores acumulados, no tasa actual. Revisa RX/TX errors/dropped." ip -s link
 inspect "Direccionamiento" "IPv4 y prefijos" "Consulta direcciones, prefijos y estados de interfaz." ip -brief -4 address
 addr4=$(bounded ip -brief -4 address 2>&1); rc=$?
 if ((rc!=0)); then card "Direccionamiento" "Asignación IPv4" info "No se pudo verificar la asignación IPv4." "$addr4"
 elif printf '%s\n' "$addr4" | awk '$1!="lo" && $0 ~ /169\.254\./{f=1} END{exit !f}'; then card "Direccionamiento" "Asignación IPv4" warn "Dirección IPv4 link-local (169.254/16). Si esperabas DHCP, revisa servidor y acceso a la VLAN." "$addr4"
 elif printf '%s\n' "$addr4" | awk '$1!="lo" && $2=="UP" && NF>2{f=1} END{exit !f}'; then card "Direccionamiento" "Asignación IPv4" ok "Al menos una interfaz activa tiene IPv4. No verifica DHCP ni Internet." "$addr4"
 else card "Direccionamiento" "Asignación IPv4" warn "No se observa IPv4 en interfaces UP; comprueba el direccionamiento." "$addr4"; fi

 inspect "Direccionamiento" "Rutas IPv4" "Tablas locales; pueden existir VPN y varias rutas." ip -4 route show
else
 card "Adaptadores" "Interfaces y direcciones IPv4" info "iproute2 no está disponible; consulta la ficha técnica." ""
fi
if has nmcli; then
 inspect "Adaptadores" "Wi-Fi y conexión activa" "Estado y perfiles activos de NetworkManager; no se pide ningún secreto." nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device status
 inspect "Direccionamiento" "Método IP de conexiones activas" "Datos de dispositivo: IP, DNS, gateway y DHCP cuando están publicados." nmcli -f GENERAL,IP4,DHCP4 device show
fi
if has iw; then
 inspect "Adaptadores" "Interfaces Wi-Fi" "Interfaces inalámbricas existentes; sin escanear redes cercanas." iw dev
 wifi_ifaces=$(bounded iw dev 2>/dev/null | awk '$1=="Interface"{print $2}' | head -n 4)
 while IFS= read -r w; do [[ -z "$w" ]] || inspect "Adaptadores" "Asociación Wi-Fi · $w" "Estado, señal y bitrate de la asociación actual; no se exploran otras redes." iw dev "$w" link; done <<< "$wifi_ifaces"
fi
ethfacts=""
for nic in /sys/class/net/*; do
 [[ -r "$nic/operstate" && "${nic##*/}" != lo ]] || continue
 state=$(cat "$nic/operstate" 2>/dev/null)
 [[ "$state" == up ]] || continue
 speed=$(cat "$nic/speed" 2>/dev/null || true)
 duplex=$(cat "$nic/duplex" 2>/dev/null || true)
 [[ "$speed" =~ ^[0-9]+$ ]] || speed="N/D"
 ethfacts+="${nic##*/} | estado: $state | velocidad: $speed Mbit/s | duplex: ${duplex:-N/D}"$'\n'
done
if [[ -n "$ethfacts" ]]; then card "Adaptadores" "Velocidad negociada y dúplex" info "Lectura del controlador Linux; virtuales y Wi-Fi pueden no informar velocidad fiable." "$ethfacts"; fi
if [[ -r /proc/net/wireless ]]; then card "Adaptadores" "Calidad de radio" info "Estadísticas del controlador, si existen." "$(cat /proc/net/wireless)"; fi
if [[ -r /etc/resolv.conf ]]; then card "DNS" "Resolución configurada" info "Servidores de resolución; 127.0.0.53 puede representar un resolvedor local." "$(awk '$1=="nameserver"{print $2}' /etc/resolv.conf | ipv4_only)"; else card "DNS" "Resolución configurada" info "No se pudo leer resolv.conf." ""; fi
if has resolvectl; then card "DNS" "DNS por enlace" info "Servidores IPv4 de systemd-resolved." "$(bounded resolvectl dns 2>/dev/null | ipv4_only)"; fi
if [[ "$mode" != offline ]] && has ip; then
 gateways=$(bounded ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="via") print $(i+1)}' | sort -u | head -n 3)
 if [[ -z "$gateways" ]]; then card "Conectividad" "Puerta de enlace IPv4" warn "No se detecta gateway IPv4 en la tabla principal. Puede ser una red aislada o un enlace punto a punto." "Sin gateway IPv4"; fi
 while IFS= read -r g; do [[ -z "$g" ]] || ping_test "Gateway $g" "$g" -4; done <<< "$gateways"
else card "Conectividad" "Gateway" info "No sondeado: modo offline o ip no disponible." ""; fi
if [[ "$mode" == internet ]]; then
 ping_test "Conectividad pública · Cloudflare" 1.1.1.1 -4
 ping_test "Conectividad pública · Google DNS" 8.8.8.8 -4
 if has getent && has timeout; then
  d=$(timeout 8 getent ahostsv4 www.google.com 2>&1); rc=$?
  if ((rc==0)); then card "DNS" "Resolución del sistema · www.google.com" ok "El resolvedor devuelve direcciones; puede usar caché o hosts." "$d"; resolved=$(printf '%s\n' "$d" | awk 'NR==1{print $1}'); [[ -z "$resolved" ]] || ping_test "Ping a www.google.com" "$resolved" -4; else card "DNS" "Resolución del sistema · www.google.com" fail "No se obtuvo una respuesta de resolución." "$d"; fi
 else card "DNS" "Resolución pública" info "getent o timeout no disponible." ""; fi
 if has dig && has timeout; then
  servers=$(awk '$1=="nameserver"{print $2}' /etc/resolv.conf 2>/dev/null | ipv4_only | head -n 3)
  while IFS= read -r server; do
   [[ -n "$server" ]] || continue
   d=$(timeout 7 dig "@$server" www.google.com A +time=2 +tries=1 +noall +comments +answer 2>&1); rc=$?
   if ((rc==0)) && printf '%s\n' "$d" | grep -Eq '^[^;].*[[:space:]]IN[[:space:]]+A[[:space:]]'; then card "DNS" "Consulta DNS · $server" ok "Respuesta A obtenida del servidor indicado." "$d"
   elif ((rc==0)); then card "DNS" "Consulta DNS · $server" warn "No se obtuvo una respuesta A positiva; revisa el estado DNS de la evidencia." "$d"
   else card "DNS" "Consulta DNS · $server" fail "No se completó la consulta directa. Revisa timeout, filtrado y error exacto." "$d"; fi
  done <<< "$servers"
  [[ -n "$servers" ]] || card "DNS" "Consulta a servidores configurados" info "No se identificó un servidor en resolv.conf." ""
 else card "DNS" "Consulta a servidores configurados" info "dig no disponible; la resolución del sistema se informa por separado." ""; fi
 if has traceroute; then inspect "Ruta" "Ruta hacia Google DNS" "Hasta 10 saltos. Los asteriscos indican ausencia de respuesta, no necesariamente caída." traceroute -4 -n -I -m 10 -q 1 -w 1 8.8.8.8
 elif has tracepath; then inspect "Ruta" "Ruta hacia Google DNS" "Hasta 10 saltos; resultados parciales posibles." tracepath -4 -n -m 10 8.8.8.8
 else card "Ruta" "Trazado público" info "traceroute/tracepath no disponible. No se instala nada." ""; fi
else card "Internet" "Pruebas públicas" info "Pruebas públicas no incluidas en el modo elegido." "No ejecutadas."; fi
case "$mode" in local) mode_label="LOCAL · gateway";; offline) mode_label="OFFLINE · sin sondas";; internet) mode_label="INTERNET · salida opcional";; esac
{
cat <<'HTML'
<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'"><title>NetPulse</title><style>
:root{color-scheme:dark;--bg:#08111f;--panel:#111f32;--line:#26394f;--muted:#9bb0c6;--ink:#edf5ff;--green:#51dfad;--amber:#f7c665;--red:#ff8292;--blue:#8ebeff}
*{box-sizing:border-box}body{margin:0;background:radial-gradient(ellipse at 15% 0%,#17334e 0%,var(--bg) 46%);color:var(--ink);font:15px/1.55 system-ui,Segoe UI,sans-serif}
main{max-width:1280px;padding:32px 28px 60px;margin:auto}header{display:flex;justify-content:space-between;gap:24px;align-items:flex-start;padding:12px 0 24px}h1{font-size:clamp(28px,4vw,48px);letter-spacing:-.05em;line-height:1.04;margin:10px 0}h2{font-size:20px;margin-top:30px}small,.muted{color:var(--muted)}.eyebrow{font-size:12px;letter-spacing:.18em;color:var(--green);font-weight:750}.pill{padding:8px 13px;border:1px solid var(--line);border-radius:100px;background:#14283d;color:var(--blue);font-size:12px;font-weight:700;white-space:nowrap}.notice{border:1px solid #335378;background:#132840;padding:16px 20px;border-radius:16px;margin-bottom:24px}.summary{display:grid;grid-template-columns:repeat(4,1fr);gap:12px}.metric{border:1px solid var(--line);background:var(--panel);padding:16px;border-radius:16px}.metric strong{display:block;font-size:30px}.ok{color:var(--green)}.warn{color:var(--amber)}.fail{color:var(--red)}.info{color:var(--blue)}.checks{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:13px}.check{padding:18px;border:1px solid var(--line);background:var(--panel);border-radius:16px;min-width:0}.check h3{margin:6px 0 9px;font-size:18px}.check p{margin:8px 0;color:#d0dfed}.status{font-size:11px;font-weight:800;letter-spacing:.09em;text-transform:uppercase}.phase{font-size:11px;text-transform:uppercase;letter-spacing:.12em;color:var(--muted);float:right}details{margin-top:12px;border-top:1px solid var(--line);padding-top:12px}summary{cursor:pointer;color:var(--blue);font-weight:650}pre{white-space:pre-wrap;overflow-wrap:anywhere;max-height:360px;overflow:auto;background:#091320;padding:13px;border-radius:9px;color:#c9dcf1;font:12px/1.55 Consolas,monospace}footer{margin-top:30px;padding:16px 0;border-top:1px solid var(--line);color:var(--muted);font-size:12px}.actions{display:flex;gap:8px;flex-wrap:wrap;margin:20px 0}button{background:#1b334d;border:1px solid #35516c;border-radius:10px;padding:9px 14px;color:var(--ink);font:inherit;cursor:pointer}button:focus{outline:2px solid var(--blue)}@media(max-width:720px){main{padding:20px 14px}.checks{grid-template-columns:1fr}.summary{grid-template-columns:repeat(2,1fr)}header{display:block}.pill{display:inline-block;margin-top:10px}}@media print{body{background:white;color:#111;--ink:#111;--panel:white;--line:#bbb;--muted:#444;--blue:#164886}.check p,pre{color:#222}pre{background:#f3f5f7;max-height:none}.actions{display:none}.check{break-inside:avoid}.notice{background:#eee}.ok{color:#087848}.warn{color:#965d00}.fail{color:#a41425}.info{color:#184e96}}
.sectionhead{display:flex;align-items:end;justify-content:space-between;gap:14px;margin-top:30px}.sectionhead h2{margin:4px 0 12px}.sectionhead small{margin-bottom:13px}.flow{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:18px;margin:6px 0 20px}.node{position:relative;display:grid;justify-items:center;gap:6px;text-align:center;padding:18px 8px 13px;border:1px solid currentColor;background:#102239;min-height:145px;border-radius:16px}.node:not(:last-child):after{content:'›';position:absolute;right:-16px;top:50%;font-size:23px;color:#57728c;transform:translateY(-50%)}.node-icon{font-size:31px;line-height:1}.node strong{font-size:17px;color:var(--ink)}.node small{font-size:11px}.node-status{font-size:10px;font-weight:800;letter-spacing:.07em;margin-top:4px}.triage{padding:16px 20px;border:1px solid var(--line);background:#102036;border-radius:15px;margin-bottom:24px}.triage h3{margin:0 0 8px;font-size:15px}.triage #issues{display:flex;gap:8px;flex-wrap:wrap;color:var(--muted)}.issue{display:inline-block;border:1px solid currentColor;border-radius:8px;padding:5px 10px;text-decoration:none}.checks{display:block}.phasegroup{margin:20px 0}.phasegroup>h3{margin:0 0 10px;font-size:14px;color:var(--muted);letter-spacing:.1em;text-transform:uppercase}.groupgrid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}.check{padding:15px}.check h3{font-size:16px}.check .phase{display:none}.check p{font-size:13px}.check .status{font-size:10px}.selected{background:#345774;border-color:var(--blue)}.flash{outline:2px solid var(--blue)}[hidden]{display:none!important}.metric strong{font-size:28px}.actions{margin-top:24px}.checks .check pre{max-height:300px}@media(max-width:1000px){.groupgrid{grid-template-columns:repeat(2,minmax(0,1fr))}}@media(max-width:740px){.flow{grid-template-columns:1fr 1fr}.node:not(:last-child):after{display:none}.groupgrid{grid-template-columns:1fr}.sectionhead{display:block}}@media print{.flow{gap:6px}.node{background:white;min-height:100px}.node strong{color:#111}.triage{background:#f2f2f2}.groupgrid{grid-template-columns:1fr 1fr}}
.device-panel{background:linear-gradient(130deg,#162b42,#101e30);border:1px solid #33516b;border-radius:20px;padding:20px;margin:0 0 24px}.device-panel h2{margin:4px 0 16px;font-size:23px}.device-facts{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px;margin-bottom:16px}.device-fact{background:#0d1a2a;border:1px solid #29415b;border-radius:12px;padding:11px 13px;overflow-wrap:anywhere;min-width:0}.device-fact small{display:block;color:var(--muted);font-size:11px;text-transform:uppercase;letter-spacing:.08em}.device-fact strong{display:block;margin-top:3px;font-size:14px}.device-fact:first-child strong{font-size:18px;color:var(--blue)}.iface-scroll{overflow:auto;border:1px solid #29415b;border-radius:12px}.iface-table{width:100%;border-collapse:collapse;font-size:13px;text-align:left}.iface-table th{color:#99b2ce;background:#0d1b2b;white-space:nowrap;font-size:11px;text-transform:uppercase;letter-spacing:.05em;padding:11px 12px}.iface-table td{padding:10px 12px;vertical-align:top;border-top:1px solid #293d51;overflow-wrap:anywhere}.iface-table tr:hover td{background:#1b3249}.iface-table td:first-child{min-width:150px}.iface-table td:nth-child(3){font-family:Consolas,monospace;white-space:nowrap}.iface-table td:nth-child(4){min-width:155px}.iface-table td:nth-child(5),.iface-table td:nth-child(6){min-width:110px}.iface-table td small{display:block;color:var(--muted);font-size:11px}.iface-table td .up{color:var(--green)}.iface-table td .down{color:var(--amber)}.device-note{font-size:12px;color:var(--muted);margin:10px 0 0}.iface-table td .mono{font-family:Consolas,monospace;white-space:nowrap}@media(max-width:850px){.device-facts{grid-template-columns:repeat(2,minmax(0,1fr))}}@media print{.device-panel,.device-fact,.iface-table th{background:white;color:#111}.device-fact strong,.device-fact:first-child strong{color:#111}.iface-scroll{overflow:visible}.iface-table{font-size:9px}.iface-table td,.iface-table th{padding:4px;white-space:normal!important;min-width:0!important}}
</style><main><header><div><div class="eyebrow">NETPULSE / TELECOM OPERATIONS</div><h1>Diagnóstico de red</h1>
HTML
printf '<small>%s · %s</small></div><span class="pill">%s</span></header>\n' "$(escape "$(hostname)")" "$(escape "$(date -Is)")" "$mode_label"
device_overview
printf '<section class="summary"><div class="metric"><small>Pruebas correctas</small><strong class="ok">%s</strong></div><div class="metric"><small>Requieren revisión</small><strong class="warn">%s</strong></div><div class="metric"><small>Pruebas fallidas</small><strong class="fail">%s</strong></div><div class="metric"><small>Datos / no verificadas</small><strong class="info">%s</strong></div></section>\n' "$ok" "$warn" "$fail" "$info"
cat <<'HTML'
<div class="sectionhead"><div><div class="eyebrow">02 / CONECTIVIDAD</div><h2>Mapa de diagnóstico</h2></div><small>Selecciona una fase para consultar las pruebas</small></div>
<nav id="flow" class="flow" aria-label="Fases del diagnóstico"></nav>
<div class="triage" id="triage"><h3>Prioridad de soporte</h3><div id="issues"></div></div>
<div class="actions"><button id="filter-all" class="selected">Todas</button><button id="filter-issues">Solo incidencias</button><button onclick="for(const d of document.querySelectorAll('details'))d.open=true">Abrir evidencias</button><button onclick="for(const d of document.querySelectorAll('details'))d.open=false">Cerrar evidencias</button><button onclick="window.print()">Imprimir / PDF</button></div><h2>Detalle de comprobaciones</h2><section class="checks">
HTML
cat "$cards"
cat <<'HTML'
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
HTML
} > "$report"
printf '\nInforme creado: %s\n' "$report"
