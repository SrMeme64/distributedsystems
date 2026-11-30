# Plan de migración de plataforma: Kubernetes, colas, IaC, CI/CD, observabilidad y seguridad

Este plan complementa [ToDo.md](./ToDo.md). Describe la migración del stack
basado en Compose (consulta [README.md](./README.md)) a Kubernetes con las
tecnologías que se detallan a continuación. Docker Compose se conserva como
entorno local de desarrollo.

## Estado de la implementación local

La implementación funcional local usa un nodo Minikube en este equipo Linux;
sirve para desarrollo y pruebas, no para alta disponibilidad. Todos los
servicios y datos dependen de este host. El stack Compose y sus volúmenes de
datos se conservan por separado y se detienen (no se eliminan) mientras se
ejecuta Minikube para evitar competir por memoria. El overlay local
ejecuta web/API, MariaDB y MongoDB de una réplica, RabbitMQ, worker y Redis
descartable; las bases de datos y RabbitMQ usan PVC. Wazuh 4.14.11 (manager
maestro/worker, indexer, dashboard y un agente) está desplegado en el mismo
nodo. LGTM está activo con un límite de 2 GiB. El smoke completo comprueba la
tienda, trazas, dashboard y métricas HTTP y de profundidad/DLQ de RabbitMQ.
Nginx propaga contexto W3C, pero no produce spans propios con la imagen actual.

La topología inmediata acordada es un clúster K3s de dos nodos: server en la
laptop Linux Mint de Javier y agent Ubuntu/WSL2 en la PC Windows 11 de Adriana,
ambos en la LAN del router Telmex (server por Wi-Fi, PC por Ethernet). El
server K3s `v1.37.2+k3s1` ya está instalado y `linux-server` está `Ready`;
el agent `adriana-win11-wsl` también está `Ready`. La validación HTTP
Pod-a-Pod expiró incluso después de reiniciar WSL; el handshake WireGuard
sigue sin completarse. No se desplegaron cargas del proyecto en K3s. La
configuración actual usa Flannel `wireguard-native`; no se debe exponer el API
fuera de la LAN ni hacer port-forwarding. Está documentada en
[la guía de dos nodos](./infra/k3s/GUIA-CLUSTER-2-NODOS.md). Es un server más
un agent, no un control plane HA. La VM Ubuntu en la laptop Linux se aplaza y
podría añadirse después como tercer agent, una vez comprobados recursos y red.
Las tres VMs Terraform con etcd integrado pertenecen a un diseño anterior en
una red NAT aislada y no implementan esta topología.

Esto no es una migración a producción: los datos de Compose no se migraron y
la validación del nuevo clúster K3s de dos nodos, HA de RabbitMQ/bases de
datos y LGTM de producción siguen pendientes. Terraform ya creó localmente
tres VM de 2 GiB del diseño anterior, pero están apagadas; la aplicación
funcional sigue en el perfil Minikube de un nodo (actualmente detenido), y el
K3s recién instalado todavía no tiene las cargas del proyecto. La fase original
5 (Flux/GitOps) es opcional según
la indicación docente y se excluyó intencionalmente; no es un pendiente del
proyecto. Tampoco
se implementan sus dependencias opcionales de reconciliación, promoción
automática o cifrado de Secrets en Git. Los despliegues locales se revisan y
aplican manualmente. Consulta los límites en [README.md](./README.md), los
comandos en [deploy/README.md](./deploy/README.md) y los procedimientos en
[deploy/RUNBOOKS.md](./deploy/RUNBOOKS.md).

### Avances del proyecto local

- La aplicación se desplegó y probó funcionalmente en Minikube de un nodo:
  web/API, MariaDB, MongoDB, Redis, RabbitMQ y worker. Wazuh y LGTM también
  se ejecutaron localmente; el smoke valida la tienda, trazas, dashboard y
  métricas HTTP y de RabbitMQ. Esto es una demostración de un solo nodo, no HA.
- Se desarrollaron los manifiestos Kustomize, la configuración de servicios,
  pruebas de resiliencia/recuperación y scripts locales. Los resultados de
  rendimiento disponibles corresponden a Minikube y están en
  [deploy/RESULTADOS-RENDIMIENTO-LOCAL.md](./deploy/RESULTADOS-RENDIMIENTO-LOCAL.md);
  no son mediciones del clúster K3s.
- Se prepararon módulos Terraform y se crearon tres VMs de un diseño anterior
  de etcd; siguen apagadas y no forman parte del clúster de dos equipos.
  CI/publicación de imágenes, escaneos, SBOM, procedencia y firma se validaron
  en GitHub. Flux/GitOps se excluyó intencionalmente según la indicación
  docente.

### Informe de cierre del intento K3s de dos nodos (29/11/2026)

**Avances comprobados**

- Se instaló K3s `v1.37.2+k3s1` en Linux Mint y se unió Ubuntu 24.04/WSL2 de
  la PC Windows 11 como agent. Tras reiniciar WSL, ambos nodos volvieron a
  `Ready`.
- Se verificó Flannel `wireguard-native`, la ruta del Pod remoto, el socket
  UDP 51820 de WireGuard en WSL, la coincidencia de las claves públicas y la
  regla Hyper-V activa de entrada UDP 51820 limitada a la IP del server.
- Se repitió `./infra/k3s/test-pod-network.sh` desde Linux Mint. La prueba
  terminó con timeout en HTTP; el script eliminó sus Pods de diagnóstico.
  No se desplegó la tienda.

**Resultado del diagnóstico**

- El handshake más reciente de WireGuard permaneció en `0` en ambos nodos.
  WSL envió intentos de handshake y su contador de recepción seguía en `0`.
- En Linux Mint, `tcpdump` observó paquetes UDP de 148 bytes desde WSL y
  respuestas de 92 bytes hacia WSL. Una captura dentro de WSL solo vio los
  paquetes salientes.
- Pktmon confirmó que la respuesta del server llega a la interfaz física de
  Windows, pero Windows la descarta antes de entregarla al adaptador de WSL.
  Registró `INET: transport endpoint was not found` e `Inspection drop` en el
  componente 127. La regla Hyper-V aparece habilitada y permitida en
  `ActiveStore`, y WSL usa `networkingMode=mirrored`, `firewall=true`,
  WSL 2.7.13 y kernel 6.18.33.2-2. WSL reporta WireGuard escuchando en UDP
  51820.
- La evidencia localiza el fallo en el trayecto de entrega/inspección de
  Windows hacia WSL; **no identifica el filtro o proveedor WFP responsable**.
  Una captura WFP anterior se detuvo antes de ejecutar el tráfico y otra
  consulta produjo `FWP_E_INVALID_INTERVAL`; por ello no hay evidencia para
  afirmar una causa raíz más específica ni una corrección segura.

**Por qué no se completó la migración**

Sin handshake ni conectividad Pod-a-Pod validada, aplicar las cargas de la
tienda en K3s no sería una prueba funcional y podría ocultar el problema de
red. Por eso se mantuvo el clúster sin cargas de aplicación, no se migraron
datos desde Compose/Minikube y no se reportan resultados de rendimiento para
K3s. Los resultados existentes de rendimiento corresponden al Minikube de un
nodo y no representan esta topología.

La demostración K3s de dos nodos queda bloqueada hasta identificar y resolver
el descarte en Windows/WSL y hasta que el script HTTP pase en ambas direcciones.
El estado `Ready` de los nodos solo confirma la conexión al control plane; no
demuestra la red de Pods. Tampoco se afirma alta disponibilidad: un server y
un agent no proporcionan HA del control plane ni tolerancia a pérdida del
server. Las fases de producción (HA de datos/colas, backend Terraform remoto,
TLS, políticas de admisión, telemetría productiva, migración con DNS y SLO
sostenidos) permanecen fuera de lo validado en este laboratorio.

## Decisiones tecnológicas

| Área | Elección | Motivo |
|---|---|---|
| Clúster | **K3s** (objetivo inmediato: 1 server + 1 agent; posible tercer agent en VM después; Minikube de un nodo para la implementación funcional actual) | Ligero y multinodo. Dos nodos no ofrecen control plane HA; etcd HA requiere tres nodos server. |
| IaC | **Terraform** (compatible con OpenTofu) | Proveedores consolidados para hosts K3s, Helm, Kubernetes y recursos cloud/VM. |
| Despliegue | **kubectl + Kustomize** | Se revisa y aplica explícitamente desde el equipo operador; GitOps es opcional y se omite. |
| CI/CD | **GitHub Actions + GHCR** | Pruebas, escaneo, publicación, SBOM y firma de imágenes; no tiene acceso al clúster local. |
| Colas | **RabbitMQ** (Cluster Operator) | Colas durables, reintentos y mensajes de descarte; NATS JetStream es la alternativa. |
| Observabilidad | **OpenTelemetry + Grafana LGTM** (Loki, Grafana, Tempo y Prometheus local; Mimir es objetivo de producción) | Unifica logs, métricas y trazas; Nagios se conserva para comprobaciones externas cuando haya un entorno externo. |
| Seguridad | **Wazuh** y controles nativos de Kubernetes | IDS de host/contenedor, FIM, detección de vulnerabilidades y cumplimiento. |

## Arquitectura objetivo

```mermaid
flowchart LR
    gh[Repositorio GitHub] -->|push / PR| gha[GitHub Actions<br/>compilar, probar, escanear y publicar imagen]
    gha --> reg[(Registro de contenedores)]
    operador[Operador local] -->|revisa y aplica Kustomize| k3s
    tf[Terraform local] -->|aprovisiona nodos K3s| k3s

    subgraph k3s["Clúster K3s inmediato (1 server + 1 agent)"]
        ing[Ingress + TLS] --> web[Deployment Nginx]
        ing --> api[Deployment API]
        api --> redis[(Redis HA)]
        api --> galera[(MariaDB Galera + proxy)]
        api -->|publica| mq[[RabbitMQ]]
        mq --> worker[Deployment worker]
        worker --> mongo[(MongoDB replica set)]
        worker --> redis
        web & api & worker -->|OTLP| otel[Collector OTel]
        otel --> lgtm[Loki / Tempo / Mimir / Grafana]
        wazuhagent[Wazuh agents DaemonSet] --> wazuh[Wazuh manager + indexer + dashboard]
    end
    nagios[Comprobaciones externas Nagios] --> ing
```

## Casos de uso de colas

1. **Escritura asíncrona de reseñas:** `POST` de reseña → la API valida y
   publica en `reviews.created`; un worker guarda en MongoDB. Se requieren
   claves de idempotencia, reintentos con espera incremental y una cola DLQ
   (`reviews.dlq`).
2. **Invalidación de caché:** los cambios del catálogo publican
   `catalog.changed`; los workers (o los Pods de la API mediante un exchange
   fan-out) eliminan claves acotadas de Redis.
3. **Calentamiento de caché y protección contra estampidas:** un solo worker
   consume `catalog.refresh` y vuelve a llenar la caché, de modo que los
   fallos de caché no consulten todos MariaDB (atiende el punto 4 de ToDo).

## Fases

### Fase 0 – Requisitos previos

- [x] Añadir imágenes versionadas y sin privilegios para `web` y
  `application`, junto con endpoints API `/healthz` y `/readyz`. El overlay
  local aplica ejecución sin privilegios y sistema de archivos de solo lectura
  a esas cargas.
- [x] Mantener las direcciones de dependencias de la API en variables de
  entorno; el overlay de Kubernetes local proporciona sus valores en la
  configuración de las cargas.
- [x] Elegir GHCR y etiquetas inmutables `sha-<commit>` más etiquetas semver
  al publicar tags `v*`.

### Fase 1 – IaC con Terraform

- [x] Crear y validar `infra/terraform/` con los módulos `network`,
  `k3s-nodes` y `storage`.
- [x] Aprovisionar tres VM locales de 2 GiB con libvirt para el diseño
  anterior de tres servidores etcd; están creadas y apagadas. No son los tres
  nodos de la nueva topología objetivo.
- [ ] Completar y validar la topología inmediata de un server físico y un
  agent Ubuntu/WSL2 en Windows 11. Ambos nodos K3s aparecen `Ready`; Windows
  recibe y descarta la respuesta UDP antes de que llegue a WSL, y falta
  identificar el filtro responsable y validar tráfico Pod-a-Pod. Una VM
  Ubuntu local queda como ampliación opcional, no requisito actual. Esta
  topología no proporciona HA del control plane.
- [x] Mantener el estado local de `dev` excluido de Git y protegido con
  permisos de usuario.
- [ ] Elegir un backend remoto con cifrado, versionado y bloqueo antes de
  compartir el estado o definir producción.
- [x] Ejecutar `terraform fmt`, `validate`, TFLint y Checkov en CI para la raíz
  de desarrollo.
- [x] Alternativa local funcional: perfil Minikube de un nodo para desplegar y
  probar toda la aplicación en este equipo; no proporciona HA.

> **Decisiones tomadas:** para desarrollo se eligió KVM/libvirt local,
> Terraform CLI ejecutado en este equipo y estado local independiente para
> `dev` para un diseño anterior de tres servers etcd. La topología inmediata
> de un server y un agent ya está desplegada a nivel de nodos, pero no se ha
> validado la red Pod-a-Pod; su procedimiento y precondiciones de red están en
> [la guía K3s de dos nodos](./infra/k3s/GUIA-CLUSTER-2-NODOS.md). La
> configuración Terraform existente está en
> [infra/terraform](./infra/terraform). El estado local registra tres VM de
> 2 GiB, actualmente apagadas; KVM/libvirt están disponibles. No se verificó
> K3s, etcd ni kube-vip en ellas. No arrancarlas junto con Minikube, cuyo
> contenedor tiene un límite de 6 GiB. Producción no está definida.
> El bootstrap inicial de K3s usa `192.168.250.11`; después se aplica
> manualmente el DaemonSet kube-vip desde
> [infra/k3s/kube-vip](./infra/k3s/kube-vip) para habilitar la VIP
> `192.168.250.10`. K3s y kube-vip aún no se han iniciado ni verificado sobre
> esas VM.

### Fase 2 – Cargas de Kubernetes

- [x] Añadir una base Kustomize y overlay local iniciales para web, API,
  ConfigMaps, Services y servicios de datos independientes de desarrollo.
- [x] Añadir un worker local para reseñas y RabbitMQ; faltan los overlays de
  producción e Ingress.
- [ ] Sustituir HAProxy + Keepalived por Service/Ingress (K3s incluye Traefik)
  y MetalLB para una VIP en bare metal. En este Minikube de un nodo se usan
  Services y port-forward local; no hay una VIP productiva ni tráfico externo
  que migrar.
- [x] Definir recursos locales, sondas API/web, PodDisruptionBudgets y
  restricciones de distribución por topología.
- [ ] Añadir HPA para producción. No se instaló Metrics Server y una sola
  máquina sin capacidad de escalar nodos no permite demostrar elasticidad.
- [ ] Desplegar la capa de datos mediante operadores: MariaDB Operator
  (Galera) con MaxScale/ProxySQL, MongoDB Community Operator (replica set),
  Redis Sentinel/operator y RabbitMQ Cluster Operator. En el overlay local se
  usan cargas simples de una réplica; los operadores no convertirían este nodo
  en un servicio tolerante a fallas y añadirían carga al host.
- [ ] Añadir NetworkPolicies (denegación por defecto y reglas explícitas por
  capa). El Minikube local usa kindnet; no se aplican reglas hasta verificar
  que el CNI elegido las haga cumplir. El CNI no se cambiará en el clúster con
  PVC en uso solo para marcar esta casilla: un reemplazo exige plan de
  migración y puede requerir recrear el clúster.

### Fase 3 – Colas

- [ ] Desplegar RabbitMQ productivo (3 réplicas, quorum queues y volúmenes
  persistentes) con el Cluster Operator. En el nodo local hay una réplica
  persistente, sin tolerancia a la pérdida del nodo.
- [x] Añadir el publisher local y el worker de reseñas en
  [index.js](./application/index.js) y [worker.js](./application/worker.js);
  el overlay de producción sigue pendiente.
- [x] Versionar exchanges, colas de reintentos y descarte, y el esquema de
  mensajes locales en [review-queues.js](./application/review-queues.js) y
  [review-message.js](./application/review-message.js).
- [x] Exportar métricas locales de profundidad/DLQ y alertar sobre DLQ no vacía
  o backlog sostenido con el plugin Prometheus integrado de RabbitMQ.
- [ ] Definir y alertar el retraso de consumo según un objetivo de servicio;
  falta fijar cuánto tiempo puede esperar una reseña según el requisito del
  producto.

### Fase 4 – CI/CD con GitHub Actions

- [x] Añadir un workflow para PR y push con pruebas API, auditoría de
  dependencias API/web, construcción de imágenes y renderizado de Kustomize.
- [x] Escanear las imágenes de API/web con Trivy y validar manifiestos con
  kubeconform, además de `terraform validate`, TFLint y Checkov.
- [x] Configurar el workflow para que, tras el CI exitoso en `main` o tags
  `v*`, publique en GHCR con etiquetas SHA/semver, SBOM y procedencia BuildKit,
  y firme digests con cosign keyless usando OIDC de GitHub Actions. Validado
  con una ejecución exitosa de publicación en GitHub Actions el 29/11/2026.
- [x] Mantener el despliegue manual y revisado con `kubectl`; Actions no tiene
  acceso al clúster local ni aplica Terraform.
- [ ] Configurar protección de rama y permisos/visibilidad de paquetes en
  GitHub; depende de la configuración del repositorio.

### Fase 5 – Observabilidad (OpenTelemetry + LGTM)

- [x] Ejecutar un backend de desarrollo local `grafana/otel-lgtm` con
  recursos limitados y volumen Docker persistente.
- [x] Aprovisionar un dashboard local de API para tasa de solicitudes,
  latencia p95 y tasa de aciertos de caché del catálogo.
- [x] Añadir SLI locales de disponibilidad y latencia con etiquetas de baja
  cardinalidad; excluir las sondas de salud.
- [x] Scraping de las métricas detalladas de colas RabbitMQ mediante el
  Prometheus receiver de OpenTelemetry; dashboard local de backlog y DLQ.
- [x] Añadir alertas locales para DLQ no vacía y backlog sostenido. El umbral
  es ilustrativo y no sustituye un objetivo de consumo acordado.
- [x] Definir objetivos locales de demostración (99% de disponibilidad en
  siete días y p95 <= 500 ms) y reglas Prometheus para disponibilidad,
  latencia y consumo rápido del presupuesto de error.
- [x] Exponer las reglas en la página local de alertas de Prometheus. La
  evaluación es local; no hay Alertmanager ni notificaciones externas.
- [ ] Desplegar LGTM de producción con Helm: Loki, Tempo, Mimir, Grafana
  y Alloy o el Collector OTel como gateway.
- [x] Instrumentar spans/métricas HTTP de la API y exportarlos por OTLP a
  través del Collector local hacia Tempo y Prometheus.
- [ ] Completar instrumentación con OpenTelemetry:
  - [x] API Node.js: HTTP, MySQL2 y MongoDB; se exportan los resultados de
    caché como métrica.
  - [x] Los spans de comandos Redis v5 no registran claves ni valores.
  - [x] Spans AMQP de productor/consumidor con propagación W3C por los
    encabezados de mensajes RabbitMQ.
  - [x] Navegador: instrumentar solicitudes `fetch` con OpenTelemetry Web y
    exportar spans por la ruta del Collector en el mismo origen.
  - [x] Nginx: reenviar `traceparent`/`tracestate` a la API y proxy de
    exportación OTLP. Los spans nativos de Nginx siguen pendientes porque no
    hay un módulo compatible con la imagen Nginx Alpine mantenida y sin
    privilegios.
- [x] Añadir un Deployment Collector OTLP local con sondas, recursos limitados
  y reenvío al backend LGTM local.
- [ ] Collector OTel de producción como DaemonSet (agente) y Deployment
  (gateway): recibe OTLP; envía trazas a Tempo, métricas a Mimir y logs a Loki;
  añade el procesador `k8sattributes`.
- [ ] Completar dashboards RED por servicio, tasa de aciertos de caché, salud
  del clúster Galera, profundidad RabbitMQ y saturación de nodos/Pods. Añadir
  alertas con Grafana/Alertmanager.
- [x] Definir SLO de demostración y alertas locales de consumo de presupuesto
  de error; falta validar objetivos con una carga representativa antes de
  considerarlos objetivos de servicio.
- [ ] Mantener Nagios como monitor externo de caja negra (HTTP, vencimiento de
  TLS y conectividad de la API Kubernetes), fuera del clúster, migrando las
  comprobaciones de [architecture.cfg](./nagios/architecture.cfg). Evitar
  duplicar alertas de métricas internas.

### Fase 6 – Seguridad

- [x] Desplegar Wazuh 4.14.11 en `wazuh`: indexer de una réplica, manager
  maestro/worker, dashboard y un agente DaemonSet en el nodo Minikube. Las
  imágenes y manifiestos provienen de la versión upstream fijada por el script
  local; no es alta disponibilidad.
- [x] Habilitar y comprobar conexión del agente, FIM sobre una carpeta
  efímera de prueba, SCA, rootcheck e inventario del contenedor agente. No
  equivale a monitorear el host Linux ni a un CIS benchmark del nodo.
- [ ] Recoger auditoría Kubernetes, logs de contenedores y logs del host. No
  se montan `/var/log`, `/var/lib` ni el socket del runtime; el nodo Docker de
  Minikube no da visibilidad del host automáticamente.
- [ ] Integrar alertas Wazuh con Grafana/Slack; ajustar reglas y respuestas
  activas con cautela.
- [x] Aplicar controles base: namespace con Pod Security Admission `baseline`,
  auditoría/advertencia `restricted`, y contenedores web/API/worker/Collector
  no-root y con filesystem de solo lectura donde corresponde. Los recursos de
  datos aún emiten advertencias `restricted`.
- [x] Deshabilitar el montaje automático del token de ServiceAccount en las
  cargas locales que no consultan la API de Kubernetes. No se asignan permisos
  Kubernetes a la aplicación; kube-vip conserva su RBAC dedicado para el
  clúster K3s separado.
- [x] Reducir superficie de las imágenes: quitar npm de la imagen API de
  runtime y actualizar los paquetes de seguridad de Alpine/Nginx, retirando
  módulos dinámicos Nginx no utilizados. Las imágenes construidas localmente
  pasaron Trivy sin hallazgos HIGH/CRITICAL.
- [ ] Aplicar Pod Security Admission `restricted` de forma obligatoria a todo
  el namespace, completar RBAC mínimo y ejecutar el CIS benchmark con
  kube-bench. No se fuerza `restricted` con los manifiestos actuales: MariaDB
  y MongoDB aún no declaran los contextos necesarios y RabbitMQ prepara el PVC
  local con un init container que usa `CHOWN`. Antes hay que adaptar y volver a
  probar cada Pod, no ignorar las advertencias.
- [ ] Añadir NetworkPolicies por capa y verificar su efecto con el CNI elegido.
  El CNI observado en Minikube es kindnet y no hay políticas instaladas; no se
  presentarán como protección efectiva sin verificar enforcement.
- [ ] TLS en Ingress con cert-manager. mTLS y malla de servicios son
  opcionales y se excluyen del alcance.
- [x] Mantener el usuario de MongoDB con rol `readWrite` solo en la base de
  reseñas, y proteger Redis con ACL: usuario local sin acceso por defecto y
  permisos de comando/clave limitados a la caché del catálogo.
- [ ] Aplicar y verificar la separación de credenciales de MariaDB en Minikube.
  El overlay y los scripts ahora preparan `store_api_ro` con `SELECT` únicamente;
  falta aplicar el bootstrap al PVC existente, comprobar que lecturas pasan y
  escrituras se rechazan. La identidad heredada se elimina solo después del
  rollout del API; Compose conserva su cuenta independiente.
- [ ] Autenticación de API y limitación de tasa en Ingress. El overlay local no
  tiene Ingress ni un limitador global; no se presenta un límite por réplica
  como protección distribuida.
- [x] Cadena de suministro: escaneo Trivy en CI, publicación de SBOM y firma
  de imágenes cosign keyless; Dependabot para npm y GitHub Actions.
- [ ] Verificación de firmas en admisión con política Kyverno. La firma por sí
  sola no bloquea imágenes no verificadas.

> **Límite de alcance:** se completó el laboratorio local de Wazuh, no una
> instalación HA. Los servicios Wazuh (manager, worker, indexer y dashboard)
> son `ClusterIP`; el acceso al dashboard es mediante port-forward de loopback.
> El agente no monta rutas del host; FIM solo se comprobó en una carpeta
> efímera de su contenedor. SCA, rootcheck e inventario describen ese
> contenedor, no el host Linux. El smoke completo también pasó con LGTM activo
> y limitado a 2 GiB. Se observaron aproximadamente 4 GiB para Minikube
> (límite 6 GiB); son mediciones puntuales. Los managers solicitan 768 MiB y
> tienen límite de 1 GiB cada uno porque el límite upstream de 512 MiB causó
> reinicios OOM. Detener LGTM cuando no se use para liberar memoria. No
> conceder acceso privilegiado ni montar logs del host sin revisar rutas y
> permisos.

### Fase 7 – Migración y validación

- [ ] Migrar datos/usuarios y tráfico de Compose gradualmente mediante DNS.
  No se copian los volúmenes existentes sin ventana de corte, respaldo y plan
  de reversión acordados; no hay DNS ni destino productivo en este laboratorio.
- [x] Probar recuperación tras terminar un Pod API sin estado y volver a
  ejecutar el smoke completo con
  [test-api-pod-recovery.sh](./deploy/scripts/test-api-pod-recovery.sh).
- [ ] Validar SLO sostenidos y failover de nodo/infraestructura. El test de un
  Pod no demuestra pérdida del nodo ni resultados de siete días.
- [x] Probar respaldo y restauración aislada de MariaDB, MongoDB y definiciones
  RabbitMQ; no se respaldan los mensajes RabbitMQ.
- [x] Añadir scripts locales de respaldo y verificación de restauración
  aislada; los mensajes RabbitMQ siguen pendientes.
- [x] Escribir runbooks de despliegue, reversión, pérdida de nodo, acumulación
  de cola e incidentes de seguridad en [deploy/RUNBOOKS.md](./deploy/RUNBOOKS.md).
- [ ] Retirar HAProxy/Keepalived de la ruta productiva. Se conservan para el
  stack Compose y sus pruebas; el overlay local usa Services de Kubernetes,
  pero no sustituye una migración productiva.

## Estructura relevante del repositorio actual

```text
infra/terraform/{modules,envs/dev,envs/prod}
infra/k3s/kube-vip/              # bootstrap manual, para el K3s separado
deploy/base/
deploy/overlays/local/
deploy/platform/wazuh/
deploy/observability/
application/worker.js            # consumidor local de reseñas
.github/workflows/ci.yml         # validación y publicación condicional GHCR
```

## Orden sugerido

1. Fases 0 y 1 (imágenes y Terraform/K3s; no aplicar sin validar recursos,
   red, permisos y plan).
2. Fases 2 y 3 (cargas locales y colas; los operadores/HA quedan para un
   clúster productivo).
3. Fase 4 (CI/CD en GitHub; el despliegue local sigue siendo manual).
4. Fase 5 (OTel + LGTM local).
5. Fases 6 y 7 (controles compatibles con un nodo y validación; pérdida del
   nodo y failover multinodo no son demostrables aquí).
