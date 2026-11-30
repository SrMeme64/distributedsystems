# Guía objetivo: K3s de dos nodos entre dos equipos

> **Estado al 29/11/2026:** K3s `v1.37.2+k3s1` está instalado en Linux Mint
> de Javier y los nodos `linux-server` y `adriana-win11-wsl` están `Ready`.
> El handshake WireGuard permanece en `0` y la prueba HTTP Pod-a-Pod expira.
> Pktmon vio la respuesta UDP llegar a Windows y ser descartada antes de WSL;
> no se identificó el filtro WFP responsable. No desplegar la aplicación
> hasta resolverlo y hacer pasar la prueba en ambas direcciones. El informe
> detallado está en [PLATFORM-MIGRATION-PLAN.md](../../PLATFORM-MIGRATION-PLAN.md).

## Topología actual

```text
Red local del router Telmex
├── Laptop Linux Mint de Javier, conectada por Wi-Fi: K3s server
└── PC Windows 11 de Adriana
    └── conectada por Ethernet; Ubuntu 24.04 en WSL2 ejecuta el K3s agent
```

Son dos **nodos Kubernetes**: un servidor K3s y un agente. No es alta
disponibilidad: si la laptop de Javier o el servidor K3s falla, se pierde el
control plane; si cualquiera de los equipos se apaga o pierde conectividad,
sus cargas dejan de estar disponibles. Esta topología permite probar la
distribución entre dos equipos, pero no ofrece tolerancia a la falla del
servidor ni de la red. Una VM Ubuntu en la laptop de Javier queda aplazada;
podría añadirse después como tercer agente, pero compartiría recursos y
dominio de falla con esa laptop. La alta disponibilidad del control plane con
etcd requiere tres nodos server; este clúster no la proporciona.

Windows 11 no es un nodo Kubernetes nativo. K3s requiere Linux; el nodo de
Adriana es Ubuntu dentro de WSL2. Kubernetes upstream documenta nodos Windows
para Windows Server 2022/2025, no Windows 11. El agent WSL2 ya se unió al
control plane, pero el transporte de la red de Pods por Flannel aún no está
validado y WSL2 no equivale a un servidor Linux dedicado.

K3s está configurado con Flannel `wireguard-native`, que cifra el tráfico de
red entre Pods mediante WireGuard (UDP 51820). La LAN Telmex es el enlace entre
equipos; no configuren port forwarding ni expongan el API a Internet. Si los
nodos se conectan desde redes distintas, primero acuerden una VPN privada y
validen el transporte por ella.

## Antes de desplegar cargas: validar la red de Pods

Ambos equipos deben estar en la misma LAN Telmex y poder comunicarse entre sí.
TCP 6443 permite que el agent llegue al control plane. Se observaron paquetes
UDP 51820 en ambos sentidos en la interfaz física, pero Windows descarta la
respuesta antes de entregarla a WSL y el handshake WireGuard sigue en `0`;
eso no valida el transporte de los paquetes de Pods. Revisen el
[informe de cierre](../../PLATFORM-MIGRATION-PLAN.md#informe-de-cierre-del-intento-k3s-de-dos-nodos-29112026).
En la laptop Linux se debe reservar la IP del server en el router para que no
cambie.
Cuando el handshake esté confirmado, ejecuten
`./infra/k3s/test-pod-network.sh` desde el server; comprueba HTTP Pod-a-Pod en
ambas direcciones y limpia los Pods temporales al terminar.

Puertos necesarios para esta propuesta:

| Puerto | Protocolo | Origen → destino | Motivo |
|---|---|---|---|
| 6443 | TCP | Agente WSL2 → laptop Linux server | API y supervisor K3s |
| 51820 | UDP | Ambos nodos entre sí | Flannel `wireguard-native` (IPv4) |
| 51821 | UDP | Ambos nodos entre sí, si se usa IPv6 | Flannel WireGuard (IPv6) |
| 10250 | TCP | Ambos nodos entre sí | Kubelet/metrics-server, si se usa |

Permitan estos puertos solo entre los dos equipos y no creen reglas de
port-forwarding desde Internet. Los puertos 2379–2380 no corresponden a esta
topología: solo se necesitan entre servidores cuando se configura HA con etcd.

## Preparación de recursos

Los mínimos publicados por K3s (2 CPU/2 GiB para un server y 1 CPU/512 MiB
para un agent) son para K3s y sus componentes; **no incluyen las cargas del
proyecto**. Midan CPU y memoria disponibles en ambas PC antes de instalar.
En Windows, definan también un límite razonable de memoria para WSL2 y eviten
que el equipo entre en suspensión durante las pruebas. Para liberar memoria
en la laptop Linux, detengan Minikube y los servicios de observabilidad que
no se vayan a usar; detener Minikube conserva sus datos:

```bash
minikube stop --profile=distributed-local-one-node
```

El overlay `deploy/overlays/local` está hecho para Minikube y las imágenes
locales de ese perfil. No lo apliquen todavía en este K3s: primero hace falta
preparar imágenes accesibles desde ambos nodos y validar almacenamiento,
ubicación de datos y recursos de las cargas.

Kubernetes no parte la RAM en dos automáticamente. El scheduler usa los
`requests` de CPU/memoria de cada Pod para elegir un nodo; los `limits` acotan
su consumo. Para repartir réplicas sin estado habrá que revisar o añadir
`topologySpreadConstraints`/anti-affinity y medir cada nodo. Las bases y colas
con PVC local no se mueven a otro equipo automáticamente si su nodo falla.

## Nodo 1: server Linux Mint de Javier (ya instalado)

El servicio K3s `v1.37.2+k3s1` ya está activo. El nodo `linux-server` está
`Ready`; su IP actual se configuró como `node-ip` y `tls-san` en
`/etc/rancher/k3s/config.yaml`. Esa IP se asigna por DHCP, así que creen una
reserva DHCP en el router para que no cambie. No vuelvan a ejecutar el
instalador del server.

Para comprobar estado y versión:

```bash
sudo k3s kubectl get nodes -o wide
k3s --version
sudo systemctl status k3s --no-pager
```

Desde PowerShell en la PC de Adriana, antes de unir el agente, comprueben:
`Test-NetConnection <IP_LINUX_SERVER> -Port 6443`.

Obtengan el token del nodo en una terminal local del server:

   ```bash
   sudo cat /var/lib/rancher/k3s/server/node-token
   ```

   Trátenlo como contraseña: compártanlo únicamente por un canal privado,
   nunca en Git, capturas, este chat o mensajes públicos. No lo guarden en el
   repositorio.

## Nodo 2: PC Windows 11 de Adriana (Ubuntu en WSL2)

El agente ya se unió y el nodo `adriana-win11-wsl` está `Ready`. No reinstalen
K3s ni compartan el token. El fallo actual está en la entrega de UDP de
Windows hacia WSL; consulten el
[informe de cierre](../../PLATFORM-MIGRATION-PLAN.md#informe-de-cierre-del-intento-k3s-de-dos-nodos-29112026)
antes de modificar la red o el firewall.

### 1. Instalar WSL2 y Ubuntu

En PowerShell, con permisos de administrador cuando Windows lo solicite:

```powershell
wsl --install -d Ubuntu-24.04
wsl --update
wsl --version
wsl --set-default-version 2
wsl --list --verbose
```

Confirmen que `Ubuntu-24.04` usa versión 2. Reinicien Windows si el instalador
lo pide y completen la creación del usuario Linux.

### 2. Activar red accesible desde la LAN y systemd

Windows 11 22H2 o posterior permite el modo de red `mirrored` de WSL, que
permite que WSL acceda a la red LAN. En `%UserProfile%\.wslconfig`, agreguen estas
líneas a la sección `[wsl2]` existente; si el archivo o la sección ya existen,
intégrenlas sin borrar las demás opciones:

```ini
[wsl2]
networkingMode=mirrored
firewall=true
```

En Ubuntu, revisen `/etc/wsl.conf` y agreguen `[boot]` con `systemd=true` si
no está ya configurado:

```ini
[boot]
systemd=true
```

Reinicien WSL desde PowerShell y vuelvan a abrir Ubuntu:

```powershell
wsl --shutdown
wsl -d Ubuntu-24.04
```

En Ubuntu, comprueben que PID 1 es systemd y anoten la dirección que usarán
como `node-ip`:

```bash
ps -p 1 -o comm=
hostname -I
ip -4 route
```

Comprueben desde la laptop Linux que el agente WSL2 puede comunicarse con el
server en la LAN. La dirección que K3s anuncie debe ser alcanzable desde la
otra computadora; no asuman que cualquier IP de `hostname -I` sirve.

Para identificar la dirección de salida hacia el server, ejecuten
`ip -4 route get <IP_LINUX_SERVER>` y utilicen la dirección indicada como
`src`, solo después de comprobar que el server puede alcanzarla.

### 3. Permitir solo los puertos del nodo en el firewall de WSL

En PowerShell como administrador, reemplacen el marcador por la IP real
del server. Estas reglas permiten solo a ese peer alcanzar UDP 51820 para
Flannel WireGuard y TCP 10250 en el firewall Hyper-V de WSL; actualícenlas si
cambian las IPs. No cambien la acción global predeterminada del firewall:

```powershell
$peerIps = @("<IP_LINUX_SERVER>")
$wslCreatorId = (Get-NetFirewallHyperVVMCreator |
  Where-Object FriendlyName -eq "WSL").VMCreatorId

New-NetFirewallHyperVRule -Name "K3sFlannelWireGuard" `
  -DisplayName "K3s Flannel WireGuard from cluster peers" -Direction Inbound `
  -VMCreatorId $wslCreatorId -Protocol UDP -LocalPorts 51820 `
  -RemoteAddresses $peerIps

New-NetFirewallHyperVRule -Name "K3sKubelet10250" `
  -DisplayName "K3s kubelet from cluster peers" -Direction Inbound `
  -VMCreatorId $wslCreatorId -Protocol TCP -LocalPorts 10250 `
  -RemoteAddresses $peerIps
```

Si la laptop administra reglas mediante una política institucional, no la
eludan: pidan al administrador que autorice estas reglas limitadas. No creen
una regla `Allow` global ni desactiven Windows Firewall.

### 4. Descargar el repositorio

En PowerShell, con Git for Windows instalado (si hace falta, instálenlo con
`winget install --id Git.Git -e`):

```powershell
git clone https://github.com/SrMeme64/distributedsystems.git
cd .\distributedsystems
```

El repositorio contiene esta guía; clonarlo no instala el nodo. El agente K3s
se instala dentro de Ubuntu/WSL2. No es necesario iniciar Docker Compose ni
Minikube en la laptop para unirse al clúster.

### 5. Instalar y unir el agente

En Ubuntu/WSL2, creen el archivo de configuración protegido:

```bash
sudo install -d -m 700 /etc/rancher/k3s
sudoedit /etc/rancher/k3s/config.yaml
```

Introduzcan localmente estos valores, sustituyendo los marcadores. El token
se recibe por el canal privado acordado; no lo peguen en un comando que quede
en el historial:

```yaml
server: https://<IP_LINUX_SERVER>:6443
token: "<TOKEN_K3S_RECIBIDO_PRIVADAMENTE>"
node-ip: <IP_WSL2_ALCANZABLE>
node-name: adriana-win11-wsl
```

Guarden el archivo y aseguren sus permisos:

```bash
sudo chmod 600 /etc/rancher/k3s/config.yaml
```

Instalen exactamente la misma versión que informa el server:

```bash
curl -sfL https://get.k3s.io | \
  sudo INSTALL_K3S_VERSION="<VERSION_EXACTA_DEL_SERVER>" sh -s - agent
sudo systemctl status k3s-agent --no-pager
```

Si el servicio no inicia, revisen sus logs:

```bash
sudo journalctl -u k3s-agent -n 100 --no-pager
```

Comprueben la IP elegida, TCP 6443, UDP 51820 y las reglas de firewall. No
compartan logs si contienen información sensible.

## Comprobación desde el equipo operador

En el equipo Linux server, con su kubeconfig local:

```bash
sudo k3s kubectl get nodes -o wide
```

Los dos nodos `linux-server` y `adriana-win11-wsl` ya aparecen `Ready`, pero
eso no demuestra que Flannel pueda transportar tráfico entre Pods. El
handshake sigue sin completarse y la prueba HTTP Pod-a-Pod expira; no
desplieguen la aplicación hasta resolverlo y repetir la prueba.

Si la PC de Adriana se apaga o pierde la red, su agente quedará `NotReady`;
si la laptop Linux se apaga, se pierde además el control plane. Este arreglo
distribuye cargas, pero no ofrece disponibilidad ante esos fallos. Las bases
con volúmenes locales no se migran automáticamente cuando un nodo se pierde.

## Posible ampliación posterior

Cuando los dos nodos estén validados y haya recursos disponibles, se puede
evaluar un tercer agente Ubuntu en una VM de la laptop Linux. La VM necesitará
una IP alcanzable por ambos equipos mediante una red puente compatible o una
VPN acordada; la NAT existente no basta. Añadirla aumentaría la distribución
de cargas, pero no convertiría el control plane de un solo server en HA.

## Referencias oficiales

- [Requisitos, recursos y puertos de K3s](https://docs.k3s.io/installation/requirements)
- [Opciones de red de K3s y backend WireGuard de Flannel](https://docs.k3s.io/networking/basic-network-options)
- [Redes de WSL y modo mirrored](https://learn.microsoft.com/en-us/windows/wsl/networking#mirrored-mode-networking)
- [systemd en WSL](https://learn.microsoft.com/en-us/windows/wsl/systemd)
- [Firewall Hyper-V para WSL](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/hyper-v-firewall)
- [Nodos Windows en Kubernetes y versiones compatibles](https://kubernetes.io/docs/concepts/windows/intro/)
