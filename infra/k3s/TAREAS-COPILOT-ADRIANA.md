# Tareas para Copilot en la PC de Adriana

## Contexto comprobado

- Cluster K3s `v1.37.2+k3s1` en la LAN Telmex.
- Server: `linux-server`, `192.168.1.74`.
- Agent: `adriana-win11-wsl`, `192.168.1.67`, Ubuntu 24.04 en WSL2.
- Ambos nodos aparecen `Ready`; el servicio `k3s-agent` está activo.
- El server usa Flannel `wireguard-native`, con la interfaz `flannel-wg`;
  UDP 51820 tuvo una prueba de transporte sin pérdida. Sin embargo,
  `wg show flannel-wg latest-handshakes` en el server reportó `0`, así que
  falta confirmar un handshake real.
- La prueba real Pod-a-Pod desde `10.42.1.4` en WSL2 hacia
  `10.42.0.11` en Linux Mint expiró. No desplegar la aplicación hasta que
  esa conectividad pase.
- No copies ni muestres el token K3s. Está en el archivo local protegido de
  WSL2 y no debe ir al repositorio, a logs compartidos ni al chat.

## Diagnosticar WireGuard en WSL2

En Ubuntu/WSL2, ejecuta y reporta solo estos resultados:

```bash
sudo systemctl is-active k3s-agent
ip -brief addr show flannel-wg
ip route get 10.42.0.11
sudo wg show flannel-wg endpoints
sudo wg show flannel-wg latest-handshakes
sudo wg show flannel-wg transfer
```

La ruta a `10.42.0.11` debe usar `flannel-wg`. El peer del server debe ser
`192.168.1.74:51820`; un handshake reciente debe aparecer después de generar
tráfico. Inspecciona los logs de `k3s-agent` localmente en busca de mensajes
Flannel/WireGuard, pero no compartas logs crudos. Si `wg` no está instalado,
informa eso primero; no reinstales K3s.

Resume si el handshake es reciente y si los contadores RX/TX aumentan; no
copies claves, tokens ni la salida completa de `wg show`.

## Verificar firewall Hyper-V de Windows

En PowerShell como administrador, comprueba la regla existente para que solo
permita el puerto UDP 51820 desde el server `192.168.1.74` hacia WSL. Confirma
también que no quede una regla temporal TCP para pruebas. No desactives el
firewall, no agregues reglas globales ni abras puertos del router.

```powershell
Get-NetFirewallHyperVRule -Name "K3sFlannelWireGuard" |
  Format-List Name,Enabled,Direction,Action,VMCreatorId,Protocol,LocalPorts,RemoteAddresses
```

No cambies la configuración del server, no borres el nodo y no ejecutes
`k3s-uninstall.sh`. Comparte únicamente los estados, rutas, hora de handshake,
contadores y resultado de la regla; omite claves, tokens y cualquier secreto.

## Criterio para continuar

Detén el diagnóstico y entrega los resultados. Desde el server se repetirá la
prueba HTTP Pod-a-Pod; el trabajo de aplicación empieza solo si responde desde
ambos nodos. No apliques manifiestos de la tienda ni modifiques PVC mientras
esa prueba falle.
