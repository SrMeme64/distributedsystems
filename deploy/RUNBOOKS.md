# Runbooks del entorno local y K3s

Estos procedimientos son para el operador del laboratorio. Antes de actuar,
confirma el contexto de `kubectl` y no ejecutes comandos sobre un clúster que
no sea el de pruebas. Los cambios hechos con `kubectl` son manuales y no se
revierten automáticamente.

## Desplegar una versión

### Minikube local

Usa imágenes locales y los pasos de [despliegue local](./README.md). Este
camino no requiere GitHub ni acceso a GHCR.

### Actualizar una instalación existente con imágenes de GitHub

Este procedimiento actualiza una instalación que ya contiene los Deployments
`api`, `review-worker` y `web` en el namespace `store`. No existe todavía un
overlay K3s/producción completo; no uses estos pasos como sustituto de la
configuración de Secrets, datos, Ingress o almacenamiento.

1. Confirma que el CI del commit pasó y que la publicación de ambas imágenes
   terminó correctamente.
2. Usa la etiqueta inmutable `sha-<40 caracteres hexadecimales>` del mismo
   commit para API y web; evita `latest` para despliegues repetibles.
3. En GitHub, haz públicas las imágenes del paquete para permitir que K3s las
   descargue sin credenciales, o configura un `imagePullSecret` de solo
   lectura en el namespace `store`. No pongas tokens en Git.
4. Ejecuta `./deploy/scripts/deploy-ghcr.sh <etiqueta>` para actualizar API,
   worker y web con esa misma etiqueta y esperar sus rollouts. Ejecuta el smoke
   test antes de declarar el despliegue válido.

La publicación y firma cosign no cambian manifiestos ni despliegan el clúster.
La verificación de firmas en admisión requiere una política de Kyverno u otro
controlador, que no está instalado; verifica el digest y el estado de CI antes
de aplicar.

## Reversión de una carga

1. Identifica la etiqueta de la última versión conocida como buena y confirma
   que está disponible para el clúster.
2. Usa `kubectl -n store rollout undo deployment/api`, `deployment/web` o
   `deployment/review-worker` solo para revertir el Deployment afectado.
3. Comprueba el rollout, `/api/health` y el smoke test. La reversión de un
   Deployment no revierte cambios de esquema ni mensajes ya procesados.
4. Registra el commit, la imagen anterior y el resultado; corrige la causa
   antes de volver a publicar.

## Recuperación de un Pod API

La prueba elimina un único Pod sin estado de la API, espera a que el
Deployment lo reemplace y ejecuta el smoke de extremo a extremo. Solo corre en
el contexto `distributed-local-one-node`, requiere un nodo listo y al menos
dos réplicas API listas:

```bash
./deploy/scripts/test-api-pod-recovery.sh
```

Esto comprueba recuperación de un Pod dentro del mismo host; no demuestra
tolerancia a la pérdida del nodo ni un SLO sostenido.

## Pérdida de nodo

### Minikube de un nodo

Un fallo del host detiene todo el clúster. No hay failover ni restauración
automática. Comprueba primero el disco y Docker; luego ejecuta
`minikube start --profile=distributed-local-one-node` y revisa
`kubectl get nodes,pods,pvc -A`. No borres el perfil ni los PVC. Si un PVC no
se puede montar, detén los intentos de escritura y restaura desde un respaldo
aislado conforme a [la guía de backups](./README.md#respaldo-local).

### Diseño anterior: K3s HA de tres servidores

Comprueba el estado de los tres nodos y el quorum de etcd antes de reiniciar o
reemplazar una VM. Conserva Terraform state y los discos de los nodos. No
ejecutes `terraform destroy`, no elimines volúmenes ni vuelvas a inicializar
etcd como primer intento. Si el API sigue disponible, identifica las cargas
afectadas y sigue los procedimientos oficiales de recuperación de K3s/etcd
antes de restaurar una snapshot.

Esta sección corresponde a las tres VM server de
`infra/terraform/envs/dev`; ese diseño anterior no se ha validado en ejecución.
No describe la topología inmediata de un server en Linux Mint y un agent en
WSL2.

### Topología inmediata: un server y un agent

El server K3s está instalado y el agent WSL2 está unido; ambos nodos aparecen
`Ready`. La prueba HTTP Pod-a-Pod sigue fallando porque Windows descarta
respuestas UDP antes de que lleguen a WSL. Consulta la
[guía K3s de dos nodos](../infra/k3s/GUIA-CLUSTER-2-NODOS.md) y el
[informe de cierre](../PLATFORM-MIGRATION-PLAN.md#informe-de-cierre-del-intento-k3s-de-dos-nodos-29112026)
antes de reintentar el despliegue. No uses el procedimiento de quorum etcd
anterior: un solo server no tiene control plane HA. Si ese host o la red falla,
el API o la comunicación entre nodos puede quedar fuera de servicio.

## Acumulación de cola

1. Comprueba `kubectl -n store get pods,statefulsets` y los logs de
   `deployment/review-worker` y `statefulset/rabbitmq`.
2. Comprueba la salud de API, MongoDB y RabbitMQ; inspecciona el número de
   mensajes y la DLQ desde una sesión autenticada del broker.
3. Si el worker está sano, observa el drenado antes de escalar o reiniciar.
   No elimines la cola ni purgues la DLQ para reducir la profundidad.
4. Si hay mensajes inválidos, conserva una muestra segura sin secretos,
   corrige el consumidor y documenta cualquier redrive manual.
5. Confirma que la profundidad disminuye y que las reseñas nuevas aparecen
   correctamente antes de cerrar el incidente.

El escalado automático por profundidad de cola no forma parte del alcance;
este procedimiento no escala workers automáticamente.

## Incidente de seguridad

1. Limita la exposición del servicio afectado y conserva logs, eventos y
   evidencias relevantes antes de reiniciar o reemplazar Pods.
2. Revoca o rota los secretos comprometidos y actualiza los Secrets de
   Kubernetes por un canal privado. No incluyas valores secretos en issues,
   commits, logs ni capturas.
3. Identifica la imagen por digest y el commit asociado. Si existe una
   vulnerabilidad confirmada, detén el despliegue de esa versión y publica
   una imagen corregida.
4. Revisa `kubectl get events -A`, los logs de aplicación y los resultados de
   Trivy/cosign del workflow. Las firmas no equivalen a una política de
   admisión: actualmente no se rechazan imágenes sin firma dentro del clúster.
5. Restaura únicamente desde una copia verificada y registra alcance, acciones
   y evidencia saneada.

Wazuh está desplegado como demostración local, pero no recoge auditoría de
Kubernetes, logs del host ni de otros contenedores; no se debe afirmar que el
laboratorio genera detección o respuesta centralizada en esos ámbitos.
