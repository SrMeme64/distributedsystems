# Sistema distribuido de tres capas

Tienda web distribuida desarrollada para la materia **Sistemas Distribuidos**
(Tarea #995). La solución separa presentación, aplicación y datos, y combina
balanceo con alta disponibilidad, bases replicadas, caché y monitoreo.

**Autores:** Javier Rodriguez Rodriguez y Adriana Dzib De la Rosa  
**Docente:** Ismael Jiménez Sánchez

Javier y Adriana desarrollamos y verificamos el sistema en equipo siguiendo
las indicaciones del docente. Este README presenta la arquitectura, el uso del
stack y el mapa de pruebas; los procedimientos detallados y la evidencia se
mantienen en los documentos enlazados.

## Documentación

| Documento | Contenido |
|---|---|
| [Plan de pruebas](resilience-lab/TEST-PLAN.md) | Casos funcionales, rendimiento, disponibilidad, caos y observabilidad; herramientas y criterios esperados. |
| [Resultados de pruebas](resilience-lab/RESULTADOS-PRUEBAS.md) | Mediciones realizadas, estado de cada área, límites de alcance y evidencia visual. |
| [Resultados de rendimiento en Kubernetes local](deploy/RESULTADOS-RENDIMIENTO-LOCAL.md) | Latencias de catálogo con caché fría/caliente en el perfil Minikube de un nodo. |
| [Guía del laboratorio](resilience-lab/README.md) | Inicio del dashboard, uso de ApacheBench, Siege, JMeter y Chaos Monkey. |
| [Guía de las tres PoC LAN](PoCs/README.md) | Pasos para ejecutar carga, failover por capas y caos con un host y un cliente. |
| [Despliegue local en Kubernetes](deploy/README.md) | Minikube, Kustomize y límites del entorno de desarrollo local. |
| [Guía K3s de dos nodos](infra/k3s/GUIA-CLUSTER-2-NODOS.md) | Estado del clúster Linux Mint + Windows 11/WSL2 por LAN Telmex y validación de red entre Pods. |
| [Runbooks](deploy/RUNBOOKS.md) | Despliegue, reversión, pérdida de nodo, cola acumulada e incidentes. |

## Alcance implementado y límites

Hay dos recorridos locales distintos: el stack original Docker Compose y una
implementación de migración que se ejecuta en Minikube. Para no competir por
memoria, se detiene Compose antes de iniciar Kubernetes; ambos conservan sus
propios datos. La aplicación funcional fue validada en el perfil Minikube
`distributed-local-one-node`, actualmente detenido. También se instaló K3s
`v1.37.2+k3s1` en Linux Mint y se unió el agent Ubuntu/WSL2 de Adriana;
ambos nodos están `Ready`. No se desplegaron las cargas del proyecto en K3s:
la validación HTTP Pod-a-Pod sigue fallando por un descarte UDP en Windows
antes de que la respuesta llegue a WSL. El informe de cierre y los límites se
detallan en [PLATFORM-MIGRATION-PLAN.md](PLATFORM-MIGRATION-PLAN.md). El perfil
antiguo Minikube de tres nodos sigue detenido.

| Fase del plan | Qué sí está implementado localmente | Qué no demuestra o sigue pendiente |
|---|---|---|
| 0. Aplicación e imágenes | Imágenes locales de web/API, healthchecks, configuración por entorno y etiquetas SHA/semver para releases. | La publicación en GHCR se validó en CI; falta configurar la visibilidad de paquetes para el uso previsto por otros colaboradores. |
| 1. Infraestructura | Aplicación validada en Minikube de un nodo (perfil detenido). K3s `v1.37.2+k3s1`: server y agent Ubuntu/WSL2 aparecen `Ready` en la LAN Telmex. | La prueba HTTP Pod-a-Pod expira y el handshake WireGuard sigue en `0`. Se comprobó que Windows recibe la respuesta UDP, pero la descarta antes de entregarla a WSL; no se identificó el filtro WFP responsable. No desplegar cargas hasta que pase la prueba. Un server + un agent no es control plane HA; una VM adicional queda aplazada y las VMs Terraform existentes pertenecen a un diseño anterior y siguen apagadas. |
| 2. Kubernetes | Kustomize despliega web/API, MariaDB, MongoDB, Redis y RabbitMQ; sondas, PVC, worker y telemetría funcionan. | Operadores y bases en HA, Ingress productivo y NetworkPolicies efectivas. HPA no se instala: no hay Metrics Server ni capacidad de escalar un nodo. |
| 3. Colas | RabbitMQ local, reseñas asíncronas, idempotencia, reintentos, DLQ, métricas y alertas de backlog/DLQ probados con smoke. | RabbitMQ de tres réplicas/quorum y objetivo/alerta de retraso de consumo acordado. |
| 4. CI/CD | CI y publicación remota validados el 29/11/2026: pruebas, escaneos, validación de manifiestos/Terraform, imágenes GHCR, SBOM/procedencia y firma cosign. | Falta protección de rama y comprobar acceso/visibilidad de paquetes para otros colaboradores. El despliegue sigue siendo manual; Kyverno no verifica firmas en admisión. |
| 5. Observabilidad | LGTM local activo con límite de 2 GiB; smoke completo confirma trazas, dashboard y métricas/alertas Prometheus para RabbitMQ. | Faltan Alertmanager, telemetría del clúster, producción y validar SLO con tráfico sostenido; detener LGTM cuando no se use para liberar recursos. |
| 6. Seguridad | Demo Wazuh 4.14.11, FIM de prueba, tokens de ServiceAccount deshabilitados donde no se requieren; MongoDB y Redis tienen permisos locales acotados. Se preparó un usuario runtime de MariaDB de solo lectura, aún pendiente de aplicar y validar en el PVC existente. | Wazuh no inspecciona el host; FIM solo cubre carpeta efímera. Faltan validar el cambio de MariaDB, RBAC completo, NetworkPolicies, TLS de Ingress, autenticación/límite de tasa y política de admisión cosign. |
| 7. Validación | Smoke de extremo a extremo, prueba de recuperación de un Pod API, medición fría/caliente, respaldo/restauración aislada de MariaDB, MongoDB y definiciones RabbitMQ; runbooks. | No hay migración de datos Compose, failover del nodo ni SLO sostenido; no se respaldan mensajes RabbitMQ en tránsito. |

La fase original 5 (Flux/GitOps) es opcional por indicación del docente y se
omitió deliberadamente; por eso las fases siguientes se renumeran aquí como
5–7. Reconciliación automática, promoción entre entornos y cifrado/gestión
automática de Secrets en Git también quedan fuera de alcance y no son
pendientes de este laboratorio.

### GitHub y ejecución local

Se usa un modelo híbrido: GitHub aloja el repositorio, ejecuta CI y publica
imágenes; este equipo ejecuta Minikube/K3s y mantiene los datos. Actions
hospedado no tiene acceso al hipervisor `/dev/kvm` ni mantiene un clúster local
persistente. Hacerlo todo local requeriría reemplazar Actions y GHCR por otro
runner y un registro local. Las imágenes se despliegan manualmente después de
revisar el CI; ningún pipeline administra el clúster.

### Wazuh local: alcance comprobado

Se desplegó Wazuh 4.14.11 en el Minikube de un nodo existente: un indexer, el
manager maestro y un worker, un dashboard y un agente DaemonSet (una réplica,
porque solo existe un nodo). El agente quedó activo y se verificó por la API
que el inventario FIM contiene el archivo de prueba. También están habilitados
SCA, rootcheck e inventario de paquetes del contenedor agente; esto no equivale
a un CIS scan ni a inventariar el host Linux. La guía para repetir y validar el
laboratorio está en [deploy/README.md](./deploy/README.md).

El agente no monta rutas del host y no tiene token de ServiceAccount; los
workloads de aplicación/datos y componentes Wazuh que no consultan la API
tampoco montan automáticamente ese token. El agente observa su propio
contenedor y una carpeta efímera dedicada a la prueba FIM.
No se reciben logs de auditoría de Kubernetes ni logs de contenedores/host.
Los servicios de manager, worker, indexer y dashboard son `ClusterIP`; el
dashboard se abre con `kubectl port-forward` enlazado a loopback. La contraseña
se genera en `deploy/overlays/local/secrets/wazuh.env`, ignorado por Git y con permisos
`0600`. Es una demostración de un solo nodo: no prueba HA ni cobertura de otros
equipos.

Después de liberar memoria se inició LGTM con límite de 2 GiB y pasó el smoke
completo junto con Wazuh y la tienda. Tras la prueba de rendimiento se
observaron aproximadamente 4.08 GiB para Minikube (límite 6 GiB), 580 MiB para
LGTM (límite 2 GiB) y 5.6 GiB disponibles en el host. Son mediciones puntuales,
no una garantía de recursos.
Los managers Wazuh habían excedido el límite upstream de 512 MiB y reiniciado
por OOM; el despliegue local ahora solicita 768 MiB y limita cada manager a
1 GiB. El agente requiere ejecutarse como root dentro de su contenedor para el
inicializador oficial; no se le montan rutas del host ni se le concede modo
privileged. El namespace permite PSA `baseline` y audita/advierte sobre
`restricted`.

### Qué conservar y qué no subir

- `database/catalog.sql` y `deploy/base/catalog.sql` son copias coordinadas:
  CI verifica que coincidan. No se borra una de ellas sin cambiar también la
  inicialización y esa verificación.
- `web/site1`, `site2` y `site3`, HAProxy/Keepalived, Galera/ProxySQL, Nagios,
  `PoCs/` y `resilience-lab/` pertenecen al stack Compose o a sus pruebas y
  guías. No son recursos del overlay Minikube, pero tampoco son basura mientras
  se conserve el proyecto original y su evidencia.
- Se retiró `.DS_Store`, metadata de Finder que no es fuente del proyecto; Git
  ahora la ignora.
- Las carpetas `.terraform/` son descargas/cachés regenerables y están
  ignoradas. El estado `terraform.tfstate` contiene datos sensibles de
  infraestructura y también está ignorado: se conserva localmente, no se
  borra ni se versiona sin revisar su uso.
- `.env.exam` es el archivo de entorno de demostración que usan Compose y la
  creación de Secrets locales. Trátalo solo como configuración de laboratorio:
  `.env.exam` está versionado y Git seguirá registrando sus cambios aunque el
  patrón `.env.*` figure en `.gitignore`; nunca pongas credenciales reales en
  ese archivo ni lo uses fuera del laboratorio.
- Los respaldos locales contienen datos y permanecen fuera del repositorio.

## Arquitectura original en Docker Compose

El diseño original usa Docker Compose en un host. Los pares HAProxy y
Keepalived administran las VIP de presentación y aplicación. La capa de datos
combina MariaDB Galera y ProxySQL para el catálogo, MongoDB Replica Set para
reseñas y Redis Sentinel para la caché descartable.

```mermaid
flowchart LR
    cliente[Usuario / navegador]
    subgraph presentacion["Presentación"]
        entry["HAProxy de entrada<br/>puerto 80 publicado"]
        haprP["HAProxy master/backup<br/>Keepalived · VIP 172.30.0.250"]
        web["Nginx web1 · web2 · web3"]
        entry --> haprP
        haprP --> web
    end
    subgraph aplicacion["Aplicación"]
        haprA["HAProxy master/backup<br/>Keepalived · VIP 172.31.0.250"]
        api["API Node.js app1 · app2 · app3"]
        haprA --> api
    end
    subgraph datos["Datos"]
        proxy["ProxySQL<br/>writer 10 · backup 20 · reader 30"]
        galera["MariaDB Galera<br/>galera1 · galera2 · galera3"]
        mongo[("MongoDB replica set rs0<br/>mongo1 · mongo2 · mongo3")]
        redis[("Redis Sentinel<br/>maestro + 2 réplicas<br/>3 centinelas")]
        proxy --- galera
    end
    cliente --> entry
    web --> haprA
    api -->|"catálogo :6033"| proxy
    api -->|"reseñas"| mongo
    api -->|"caché"| redis
```

### Responsabilidades y comportamiento

- **Presentación:** HAProxy distribuye tráfico entre `web1`, `web2` y `web3`;
  Keepalived administra la VIP `172.30.0.250`.
- **Aplicación:** HAProxy distribuye solicitudes entre `app1`, `app2` y `app3`
  mediante la VIP `172.31.0.250`. La API expone catálogo, reseñas y salud.
- **Catálogo:** la API se conecta a ProxySQL (`proxysql:6033`), que enruta
  escrituras a un nodo Galera writer y lecturas a los nodos disponibles.
- **Reseñas:** MongoDB `rs0` elige automáticamente un primario entre sus tres
  miembros.
- **Caché:** Redis Sentinel vigila un maestro y dos réplicas. Si Redis no está
  disponible, el catálogo se consulta en MariaDB; la caché puede reconstruirse.
- **Monitoreo:** Nagios comprueba servicios y endpoints. Las API mantienen
  direcciones fijas `172.31.0.21`–`172.31.0.23` para que una réplica caída
  pueda generar una alerta concreta aunque Docker retire su registro DNS.

| Endpoint o ajuste | Función |
|---|---|
| `http://localhost/` | Tienda web publicada en el puerto 80. |
| `http://localhost/api/health` | Estado de API, MariaDB, MongoDB y Redis. |
| `http://localhost/api/products/cheapest` | Catálogo utilizado en las pruebas de lectura y caché. |
| `http://localhost:8090` | Dashboard local de pruebas; se inicia junto con el laboratorio. |
| `proxysql:6033` / `proxysql:6032` | Puerto de datos de la API / administración interna de ProxySQL. |
| `DB_POOL_SIZE` | Máximo de conexiones de MariaDB por réplica de API. |
| `CATALOG_CACHE_TTL_SECONDS` | Tiempo de vida de la caché del catálogo (60 s por defecto). |
| `REDIS_COMMAND_TIMEOUT_MS` | Límite de espera para comandos Redis (2000 ms por defecto). |

Este diseño tolera fallas de réplicas y procesos dentro del mismo host; no
elimina el punto único de falla del host, Docker Desktop ni del proxy de
entrada. El detalle de la configuración de datos está en
[docker-compose.yml](docker-compose.yml) y en sus directorios de servicio.

La migración a Kubernetes se desarrolla en
[PLATFORM-MIGRATION-PLAN.md](PLATFORM-MIGRATION-PLAN.md). Compose sigue siendo
el entorno local existente; la primera superposición Minikube está documentada
en [deploy/README.md](deploy/README.md).

## Estructura del repositorio

| Ruta | Propósito |
|---|---|
| `docker-compose.yml` | Servicios, redes, volúmenes, healthchecks y políticas de reinicio del stack principal. |
| `application/`, `web/` | API Node.js y nodos web Nginx. |
| `haproxy/`, `keepalived/` | Balanceo, comprobaciones y failover de las VIP. |
| `galera/`, `proxysql/`, `mongo/`, `redis/`, `database/` | Motores de datos, proxy e inicialización del catálogo. |
| `nagios/` | Definiciones de hosts, servicios y alertas locales. |
| `PoCs/` | Tres pruebas guiadas LAN y scripts de readiness, carga, failover y monitoreo. |
| `resilience-lab/` | ApacheBench, Siege, JMeter, Chaos Monkey, dashboard y volumen de resultados. |
| `deploy/` | Base Kustomize, overlay de Minikube local y scripts de construcción y smoke tests. |
| `Start-Stack.ps1`, `Stop-Stack.ps1` | Arranque y apagado ordenado del stack. |
| `Install-AutoStart.ps1` | Instalación o retirada del arranque automático al iniciar sesión. |

## Inicio de Docker Compose en Windows

Estos pasos inician el stack Compose de desarrollo; no instalan un nodo K3s.
Para que la laptop Windows 11 de Adriana participe como agente Linux en el
clúster, consulta la
[guía K3s de dos nodos](infra/k3s/GUIA-CLUSTER-2-NODOS.md).

**Requisitos:** Windows 10/11, Docker Desktop con Compose v2 y PowerShell.
Desde PowerShell, en la raíz del repositorio:

```powershell
docker compose --env-file .\.env.exam up -d --build
docker compose --env-file .\.env.exam ps
powershell -NoProfile -ExecutionPolicy Bypass -File .\PoCs\Test-StackHealth.ps1
```

La comprobación de salud debe concluir con **9/9 verificaciones**. La tienda se
publica en `http://localhost/` y la API en
`http://localhost/api/health`. La respuesta esperada es HTTP 200 con
`"status":"ok"` y las dependencias disponibles.

El archivo de entorno de demostración se pasa explícitamente a Compose para
configurar los servicios. No publiques credenciales reales ni las pegues en
capturas o resultados.

Para acceder desde una segunda laptop, obtén la IPv4 LAN del host con
`ipconfig | findstr /i "IPv4"` y usa `http://<IP_HOST>/`. Verifica primero
`Test-NetConnection <IP_HOST> -Port 80`; la guía de PoCs describe la regla de
firewall restringida si Windows bloquea la conexión.

### Iniciar el laboratorio

Con el stack principal en ejecución, inicia las herramientas y el dashboard:

```powershell
docker compose -f .\resilience-lab\docker-compose.yml up -d --build
Start-Process http://localhost:8090
```

El laboratorio se conecta a la red `distributed-three-tier_edge`; conserva el
nombre del proyecto Compose principal o configura `TARGET_PROJECT` de forma
coherente. El dashboard permite definir el destino y parámetros de las pruebas,
consultar el historial y abrir el informe HTML de JMeter. Consulta la
[guía del laboratorio](resilience-lab/README.md) antes de iniciar una prueba
que detenga contenedores.

![Panel del laboratorio de resiliencia](resilience-lab/panel-laboratorio.png)

## Mapa de pruebas

El [plan de pruebas](resilience-lab/TEST-PLAN.md) organiza la verificación en
cinco áreas. El [informe](resilience-lab/RESULTADOS-PRUEBAS.md) distingue lo
medido de los escenarios que no se ejecutaron; el plan define cobertura y no
debe interpretarse por sí solo como evidencia.

| Área | Qué verificamos | Herramientas y evidencia |
|---|---|---|
| 1. Línea base y funcionalidad | Salud de API y dependencias, ruta de catálogo, trazas, balanceo, consistencia Galera, réplica MongoDB y degradación Redis. | `Test-StackHealth.ps1`, pruebas unitarias y comprobaciones del plan. |
| 2. Rendimiento | Humo, carga, efecto de caché, tasa de errores, latencias y prueba sostenida; se documentan aparte los picos o duraciones no cubiertos. | `Invoke-LoadTest.ps1`, ApacheBench, Siege y JMeter. |
| 3. Alta disponibilidad y failover | Réplicas web/API, VIP y procesos HAProxy, Galera/ProxySQL, MongoDB, Redis/Sentinel y restauración tras la falla. | `Test-LanFailover.ps1`, `Invoke-ChaosTest.ps1` y escenarios controlados del informe. |
| 4. Ingeniería del caos | Simulación y fallas controladas de contenedores; el laboratorio permite grupos de balanceo, aplicación, datos y dependencias. | Chaos Monkey, Siege/JMeter y monitoreo de disponibilidad. |
| 5. Observabilidad y alertas | Estado y tiempos de respuesta, eventos locales Nagios y validez de su configuración. | Nagios, logs, `/api/health`, `X-Request-Trace` e informe de resultados. |

Algunos casos del plan tienen impacto importante —por ejemplo, carga de cientos
de usuarios, pérdida total de una capa o cambios de red— y no se ejecutan
automáticamente. Evalúa el alcance, acuerda límites y comprueba la restauración
antes de cada experimento. No se debe inferir que un caso pasó solo porque la
herramienta lo permita.

## Las tres PoC LAN

La carpeta `PoCs/` se conserva porque contiene los scripts ejecutables y las
instrucciones para demostrar el comportamiento desde una segunda laptop. En
cada escenario, el **host** controla Docker y restaura las fallas; el
**cliente** genera tráfico HTTP y registra la respuesta y `X-Request-Trace`.
Los pasos y comandos completos están en la
[guía de PoCs](PoCs/README.md).

1. **Carga:** mide caché fría y caliente, solicitudes por segundo, latencias y
   errores desde el cliente.
2. **Failover por capas:** comprueba una réplica API y el failover de los
   balanceadores de presentación y aplicación.
3. **Caos controlado:** detiene una réplica API durante un intervalo limitado,
   monitorea la disponibilidad y confirma su recuperación.

Las pruebas adicionales del plan —incluidas las herramientas del dashboard,
casos de datos y monitoreo— se explican en la
[guía del laboratorio](resilience-lab/README.md) y se reportan en
[RESULTADOS-PRUEBAS.md](resilience-lab/RESULTADOS-PRUEBAS.md). No se duplican
como PoC independientes porque pertenecen a los escenarios del laboratorio.

## Validación rápida y recuperación

Pruebas reproducibles desde la raíz:

```powershell
npm --prefix .\application test
docker compose --env-file .\.env.exam config --quiet
docker compose -f .\resilience-lab\docker-compose.yml config --quiet
powershell -NoProfile -ExecutionPolicy Bypass -File .\PoCs\Test-StackHealth.ps1
```

Para apagar los servicios sin borrar datos:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Stop-Stack.ps1
```

Para iniciarlos de nuevo:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Start-Stack.ps1
```

`docker compose stop` conserva contenedores y volúmenes. `docker compose down`
elimina los contenedores; `docker compose down -v` elimina también los
volúmenes persistentes y no se debe usar si se quieren conservar los datos.
Después de un reinicio, comprueba el estado con `Test-StackHealth.ps1` antes de
comenzar una PoC. Si Galera no recupera el quórum, evita un bootstrap manual
sin revisar primero la posición de recuperación y respaldar los datos.

## Resultados y evidencia

El informe de Compose del **26 de octubre de 2026** registra 9/9 comprobaciones
de readiness y 29/29 servicios activos para esa ejecución; no describe el
estado actual de Kubernetes. En la validación local del **26 de noviembre de
2026**, los 11/11 Pods de la tienda estaban listos, pasaron 16/16 pruebas
unitarias, el smoke funcional y de telemetría, la recuperación de un Pod API,
la prueba de ACL de Redis, el FIM de Wazuh y la restauración aislada de
MariaDB, MongoDB y definiciones RabbitMQ. La medición de rendimiento más
reciente, del 26 de noviembre, está descrita en
[los resultados locales](deploy/RESULTADOS-RENDIMIENTO-LOCAL.md). Son
validaciones puntuales, no una garantía de capacidad ni un objetivo SLO.

---

**Proyecto realizado por Javier Rodriguez Rodriguez y Adriana Dzib De la Rosa**
para la materia **Sistemas Distribuidos**, bajo las indicaciones del docente
**Ismael Jiménez Sánchez**.
