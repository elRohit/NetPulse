# NetPulse
# NetPulse · Diagnóstico de telecomunicaciones
**Versión 1.2.2 — Windows y Linux, solo lectura.**

Dos scripts autónomos, sin servidor, dependencias a instalar ni cuenta. El informe HTML incluye estilos y controles locales, sin CDN, telemetría ni recursos de terceros. No abre puertos de escucha ni modifica interfaces, firewall, rutas, DNS o políticas de Windows. No busca otras máquinas ni realiza escaneo de puertos.

## Windows 11 
Abre la carpeta de NetPulse en VS Code y abre una terminal PowerShell.
```powershell
.\NetPulse.ps1
```
El HTML se guarda en la subcarpeta `Informes` junto a `NetPulse.ps1` con el nombre `NetPulse-HOSTNAME-AAAAMMDD-HHMMSS-ID.html`. La terminal indica la ruta exacta.
Se usa Windows PowerShell 5.1 o posterior. Si tu organización impide ejecutar scripts, respeta su política y solicita aprobación/firma; el proyecto no cambia ni elude la política de ejecución. No requiere privilegios administrativos para las pruebas habituales. La lectura Wi-Fi puede necesitar permiso de ubicación en Windows; si el sistema deniega una lectura queda documentada.

## Linux (Debian, Arch y distribuciones con Bash)
```bash
bash NetPulse.sh
```
Abre el HTML que indica la terminal. Se guarda en la subcarpeta `Informes` junto a `NetPulse.sh`, con hostname, fecha, hora e identificador único en el nombre. Usa utilidades locales existentes: iproute2, ping, timeout; NetworkManager, iw, resolvectl, dig y traceroute/tracepath son opcionales. Si falta una utilidad no instala nada ni lanza sudo. Las distribuciones mínimas pueden mostrar comprobaciones indeterminadas.

## Modos
| Modo | Windows | Linux | Tráfico |
|---|---|---|---|
| Local (por defecto) | `.\NetPulse.ps1` | `bash NetPulse.sh` | Solo hasta 4 pings por cada gateway IPv4 detectado, máximo 3 gateways. |
| Offline | `.\NetPulse.ps1 -Modo Offline` | `bash NetPulse.sh --offline` | Sin sondas de red; lectura de configuración local. |
| Internet (explícito) | `.\NetPulse.ps1 -Modo Internet` | `bash NetPulse.sh --internet` | Además ping a 1.1.1.1 y 8.8.8.8, resolución del sistema y consulta directa a hasta tres DNS configurados (Windows: interfaces conectadas; Linux: resolv.conf, si dig está disponible), ping a la IP resuelta y trazado hacia 8.8.8.8 con límite de saltos. Utiliza conexiones de salida normales. No abre puertos de escucha. |

El modo Internet no se activa automáticamente. Si no está autorizado el tráfico saliente en tu empresa, usa Local u Offline. Se puede indicar otra carpeta con `-Salida "C:\carpeta"` o `--output /ruta`. Si el script está en una carpeta sincronizada, los informes se sincronizarán también. Para informes privados de equipos internos, copia el script a una carpeta local no sincronizada o usa una carpeta de salida local. Evita subir informes a Git; puedes excluir `Informes/` con .gitignore.

## Qué analiza
- Ficha inicial: hostname, sistema operativo y versión, fabricante/modelo, tiempo encendido; adaptadores, enlace, velocidad, MAC, cada IPv4/máscara, gateway, DNS, DHCP (servidor y vencimiento si están disponibles) y MTU. Dúplex y errores acumulados en el detalle.
- Wi-Fi: estado y datos de asociación actual cuando hay herramienta y permisos. Sin escanear redes cercanas ni leer contraseñas.
- Direcciones IPv4, máscara y prefijo, señal de APIPA, configuración DHCP, MTU, rutas y métricas, DNS.
- Pruebas opcionales: gateway, resolución del sistema (puede usar caché), latencia/pérdida ICMP, consulta DNS directa separada de la resolución del sistema y ruta acotada.
- Informe autocontenido, con mapa interactivo por fases, selector de incidencias, detalle de evidencia e impresión/PDF desde el navegador. El nombre del equipo y la fecha se obtienen durante la ejecución.

## Interpretación
Verde: esa comprobación tuvo resultado positivo; no implica que toda la red funcione. Amarillo: revisar (pérdida, ICMP sin respuesta, APIPA o falta de IPv4/gateway, por ejemplo). Rojo: una prueba explícita de DNS falló; no determina la causa. Azul: dato informativo, prueba omitida o lectura no disponible. Las interfaces virtuales pueden aparecer; una puerta de enlace que filtra ICMP no está necesariamente caída. El alcance es exclusivamente IPv4; no se deshabilita ni modifica IPv6. Un ping a un DNS público verifica ICMP, no el servicio DNS. La consulta real a nombres solo se realiza en Internet.

## Verificación y límites
- Bash: validación de sintaxis y ejecución en Debian restringido; el entorno no permitió lectura netlink, reportada como indeterminada.
- Casos simulados de éxito, pérdida, fallo de DNS: probado que Offline no llama sondas, Local solo llama al gateway e Internet usa los destinos definidos. No se incluye un informe simulado en la carpeta de producción: cada HTML se genera al ejecutar el script.
- Mapa interactivo: lógica comprobada en DOM simulado en v1.1, estructura mantenida. Ficha inicial v1.2 probada con varias NIC, direcciones y máscaras /0, /24 y /32. El HTML de producción no contiene datos de prueba. Renderizado final pendiente en navegador.
- PowerShell: revisión estática para 5.1+. Pendiente de primera ejecución en Windows real, no disponible en el entorno de verificación.
- Debian/Arch: diseño portable, sin prueba nativa de Arch aún. No se ha consultado ni modificado ningún equipo de producción.

## Si ping funciona pero nslookup no
El ping puede utilizar nombres resueltos mediante la caché o el archivo hosts. «Servidor desconocido» en nslookup puede indicar falta de registro PTR del DNS y no implica por sí mismo un fallo. Un timeout de una consulta directa sí muestra ausencia de respuesta a esa consulta. NetPulse 1.2.2 separa ambas pruebas; no cambia los servidores DNS.
