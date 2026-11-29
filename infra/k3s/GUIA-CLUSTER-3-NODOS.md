# Guía objetivo: K3s de tres nodos entre dos equipos

> **Estado:** diseño y procedimiento pendientes de validación en los equipos.
> No se ha instalado ni unido este clúster. Primero hay que demostrar
> conectividad segura entre los tres nodos en la red elegida.

## Topología acordada

```text
Red pública elegida (Internet disponible; tráfico entre clientes por validar)
├── Equipo Linux de Javier, nodo físico: K3s server (control plane)
│   └── VM Ubuntu en ese equipo: K3s agent
└── Laptop Windows 11 de Adriana
    └── Ubuntu 24.04 en WSL2: K3s agent Linux
```

Son tres **nodos Kubernetes**: un servidor K3s y dos agentes. No son tres
servidores K3s ni un control plane HA: si el equipo Linux que aloja el server
falla, se pierde el API del clúster. La VM comparte el dominio de falla y los
recursos de ese equipo; la red pública también es un punto único de
conectividad.
Para HA de etcd hacen falta tres servidores Linux y conectividad estable entre
ellos, que es otra topología.

Windows 11 no será un nodo Kubernetes nativo. K3s requiere Linux; para esta
prueba el nodo de Adriana será Ubuntu dentro de WSL2. Kubernetes upstream
documenta nodos Windows para Windows Server 2022/2025, no Windows 11. WSL2
permite ejecutar el agente Linux, pero su uso como nodo remoto de K3s aún debe
validarse en esta laptop.

## Antes de instalar: criterio de seguir o detenerse

Una red pública puede permitir Internet y FTP, pero bloquear la comunicación
entre clientes o UDP. FTP normalmente usa TCP 21 y canales de datos propios;
no demuestra que los puertos/protocolos de K3s estén permitidos. También pueden
cambiar las direcciones IP al reconectar. No instalen K3s hasta confirmar
estos puntos con los tres equipos conectados a la misma red:

1. Anoten la IPv4 y máscara/subred que realmente recibe cada nodo. No supongan
   una subred predeterminada.
2. Desde cada equipo, comprueben que puede alcanzar la dirección de los otros.
   ICMP (`ping`) puede estar bloqueado; validen además los puertos y protocolos
   requeridos abajo.
3. La laptop de Adriana debe poder alcanzar el servidor Linux por TCP 6443.
   El servidor también debe poder alcanzar la IP de WSL2.
4. En esta red pública, comprueben UDP 51820 en ambos sentidos entre todos
   los nodos antes de instalar K3s con WireGuard. Una prueba práctica es usar
   `iperf3` en el puerto 51820 antes de instalar K3s: en el receptor
   `iperf3 -s -p 51820`, y en el emisor
   `iperf3 -c <IP_RECEPTOR> -u -p 51820 -b 1M -t 3`. Repitan cambiando el
   receptor. `iperf3` también usa TCP 51820 para controlar la prueba; si lo
   abren temporalmente, limítenlo a los peers y retiren esa regla al terminar.
   Detengan `iperf3` antes de iniciar K3s.
5. Si la red pública aísla clientes, las pruebas fallan o la VM no tiene una IP
   alcanzable por ambos equipos, **deténganse**. Usen una red local que permita
   comunicación entre pares o acuerden una VPN de malla y revisen sus puertos
   antes de continuar. No expongan el API ni el tráfico de nodos a Internet.

En una red pública no usaremos el VXLAN predeterminado sin cifrar. La opción
preferida para este diseño es el backend `wireguard-native` de Flannel, que
cifra el tráfico entre nodos. Requiere que el kernel WireGuard esté disponible
en los tres nodos (incluido WSL2) y que UDP 51820 pase entre ellos. Si WSL2 no
lo soporta o la red lo bloquea, no cambien a VXLAN abierto: usen una red
privada confiable o una VPN de malla aprobada y vuelvan a validar el recorrido.

Puertos necesarios para esta propuesta:

| Puerto | Protocolo | Origen → destino | Motivo |
|---|---|---|---|
| 6443 | TCP | Ambos agentes → equipo Linux server | API y supervisor K3s |
| 51820 | UDP | Todos los nodos entre sí | Flannel `wireguard-native` (IPv4) |
| 51821 | UDP | Todos los nodos entre sí, si se usa IPv6 | Flannel WireGuard (IPv6) |
| 10250 | TCP | Nodos entre sí | Kubelet/metrics-server, si se usa |

Limiten las reglas de firewall a las IPs de los otros nodos, no a toda la red
pública. No abran UDP 8472 ni 51820 a cualquier origen. Los puertos 2379–2380
no corresponden a esta topología: solo se necesitan entre servidores cuando
se configura HA con etcd integrado.

La red puede reasignar IPs. Si no permite reservas DHCP, registren las
direcciones de cada sesión y vuelvan a validar la conectividad al reconectar;
actualicen las reglas de firewall limitadas a IPs concretas. No configuren una
IP estática sin confirmar que pertenece a la subred y no colisiona con DHCP.

Para probar el transporte UDP, si aún no tienen `iperf3`, instálenlo antes de
K3s en los nodos Ubuntu:

```bash
sudo apt-get update
sudo apt-get install -y iperf3
```

La descarga usa el Internet de la red elegida; hagan esta instalación una vez
por equipo y consideren el consumo de datos.

## Preparación de recursos

Los mínimos publicados por K3s (2 CPU/2 GiB para un server y 1 CPU/512 MiB
para un agent) son para K3s y sus componentes; **no incluyen las cargas del
proyecto**. Midan CPU y memoria disponibles en cada equipo antes de asignar
recursos a la VM o a WSL2. Para liberar memoria, detengan Minikube y los
servicios de observabilidad que no se vayan a usar; detener Minikube conserva
sus datos:

```bash
minikube stop --profile=distributed-local-one-node
```

La VM de la antigua configuración Terraform usa la red NAT privada
`192.168.250.0/24`. Esa dirección no es alcanzable desde la laptop conectada a
la red pública; **no** se debe usar como `node-ip` de este clúster. La VM necesitará
una interfaz que sí sea accesible por los otros nodos (red puente compatible
con el adaptador o una VPN de malla acordada). La compatibilidad del puente
sobre Wi-Fi debe probarse; no se da por hecha.

El overlay `deploy/overlays/local` está hecho para Minikube y las imágenes
locales de ese perfil. No lo apliquen todavía en este K3s: primero hace falta
preparar imágenes accesibles desde los tres nodos y validar almacenamiento,
ubicación de datos y recursos de las cargas.

Kubernetes no parte la RAM en tres automáticamente. El scheduler usa los
`requests` de CPU/memoria de cada Pod para elegir un nodo; los `limits` acotan
su consumo. Para repartir réplicas sin estado habrá que revisar o añadir
`topologySpreadConstraints`/anti-affinity y medir cada nodo. Las bases y colas
con PVC local no se mueven a otro equipo automáticamente si su nodo falla.

## Nodo 1: server en el equipo Linux físico

Usen una dirección que los otros dos nodos puedan alcanzar. La configuración
actual de Minikube no es este server; no ejecuten ambos clústeres a la vez
durante la primera prueba.

1. Instalen K3s con una versión aprobada y anoten la versión exacta para
   instalar la misma en ambos agentes.
2. Configuren el firewall del equipo Linux para permitir TCP 6443 desde las
   IPs de ambos agentes y UDP 51820/TCP 10250 solo entre los nodos.
3. Creen y editen `/etc/rancher/k3s/config.yaml`:
   ```bash
   sudo install -d -m 700 /etc/rancher/k3s
   sudoedit /etc/rancher/k3s/config.yaml
   ```

   Introduzcan estos valores:

   ```yaml
   node-ip: <IP_LINUX_SERVER>
   node-name: linux-server
   flannel-backend: wireguard-native
   write-kubeconfig-mode: "0600"
   ```

4. Instalen K3s server en esa versión y revisen el nodo:

   ```bash
   curl -sfL https://get.k3s.io | \
     sudo INSTALL_K3S_VERSION="<VERSION_APROBADA>" sh -s - server
   sudo systemctl status k3s --no-pager
   sudo k3s kubectl get nodes -o wide
   ```

   La configuración `server` no debe incluir `cluster-init` para esta
   topología de un solo server.
5. Desde el equipo de Adriana, comprueben el endpoint:
   `Test-NetConnection <IP_LINUX_SERVER> -Port 6443`.
6. Obtengan el token del nodo en una terminal local del server:

   ```bash
   sudo cat /var/lib/rancher/k3s/server/node-token
   ```

   Trátenlo como contraseña: compártanlo únicamente por un canal privado,
   nunca en Git, capturas, este chat o mensajes públicos. No lo guarden en el
   repositorio.

## Nodo 2: VM Ubuntu en el equipo Linux

Instalen el agente K3s en la VM con la misma versión del server. Su archivo
`/etc/rancher/k3s/config.yaml` debe tener `server`, `token`, `node-ip` y un
`node-name` único, como el ejemplo de WSL más abajo, pero con la IP de la VM.
Protejan el archivo con permisos `0600`. Configuren el firewall Linux de la VM
para permitir UDP 51820 y TCP 10250 solo desde las IPs de los otros nodos.

Antes de instalar el agente, verifiquen desde y hacia la VM esos puertos. La
NAT actual de libvirt no cumple el requisito de conectividad entrante desde la
laptop; no intenten resolverlo publicando puertos K3s en Internet.

## Nodo 3: laptop Windows 11 de Adriana (Ubuntu en WSL2)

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
habilita acceso desde la LAN. En `%UserProfile%\.wslconfig`, agreguen estas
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

No usen una dirección NAT privada de WSL. Aunque el modo `mirrored` habilita
acceso LAN, deben comprobar desde el server y la VM que esa IP de WSL es
realmente alcanzable en la red pública.

Para identificar la dirección de salida hacia el server, ejecuten
`ip -4 route get <IP_LINUX_SERVER>` y utilicen la dirección indicada como
`src`, solo después de comprobar que los otros nodos pueden alcanzarla.

### 3. Permitir solo los puertos del nodo en el firewall de WSL

En PowerShell como administrador, reemplacen los marcadores por las IPs reales
del server y la VM. Estas reglas permiten solo a esos peers alcanzar UDP
51820 y TCP 10250 en el firewall Hyper-V de WSL; actualícenlas si cambian las
IPs. No cambien la acción global predeterminada del firewall:

```powershell
$peerIps = @("<IP_LINUX_SERVER>", "<IP_VM_UBUNTU>")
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

El resultado esperado son tres nodos `Ready`: el server Linux, el agente de
la VM y `adriana-win11-wsl`. Comprueben también que las direcciones mostradas
coinciden con las IPs alcanzables desde los otros nodos. Un nodo `Ready` por
sí solo no demuestra que Flannel pueda transportar tráfico entre Pods: antes
de desplegar la aplicación, validen comunicación Pod-a-Pod en nodos distintos.

Si la laptop se apaga o pierde la red, su agente quedará `NotReady`; la
VM también se detiene si se apaga el equipo Linux. Este arreglo distribuye
cargas, pero no ofrece disponibilidad ante esos fallos. Las bases con
volúmenes locales no se migran automáticamente cuando un nodo se pierde.

## Referencias oficiales

- [Requisitos, recursos y puertos de K3s](https://docs.k3s.io/installation/requirements)
- [Opciones de red de K3s y backend WireGuard de Flannel](https://docs.k3s.io/networking/basic-network-options)
- [Redes de WSL y modo mirrored](https://learn.microsoft.com/en-us/windows/wsl/networking#mirrored-mode-networking)
- [systemd en WSL](https://learn.microsoft.com/en-us/windows/wsl/systemd)
- [Firewall Hyper-V para WSL](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/hyper-v-firewall)
- [Nodos Windows en Kubernetes y versiones compatibles](https://kubernetes.io/docs/concepts/windows/intro/)
