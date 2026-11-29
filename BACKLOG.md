# Pendientes: tecnologías y propuestas adicionales

Ideas futuras fuera del alcance actual del plan descrito en
[PLATFORM-MIGRATION-PLAN.md](./PLATFORM-MIGRATION-PLAN.md). Dependabot ya se
configuró únicamente para npm y GitHub Actions; las demás propuestas siguen
sin aprobación.

## Primeras opciones recomendadas

- [ ] Longhorn (almacenamiento replicado)
- [ ] MinIO + Velero (respaldos y almacenamiento de objetos)
- [ ] Kyverno (motor de políticas)
- [ ] Falco (detección en tiempo de ejecución)
- [ ] Flyway (migraciones de esquema)
- [ ] Renovate (actualizaciones de dependencias y charts)

## Confiabilidad y operación

- [ ] **Respaldo y recuperación ante desastres (DR):** Velero para respaldos
  del clúster y volúmenes; CRD de respaldo de MariaDB Operator y respaldos de
  MongoDB en almacenamiento de objetos. El plan pide pruebas de restauración,
  pero todavía no selecciona herramientas.
- [ ] **Almacenamiento de objetos (MinIO):** destino compartido para
  respaldos y almacenamiento de Loki, Tempo y bloques de Mimir.
- [ ] **Almacenamiento persistente:** `local-path` de K3s no se replica; usar
  Longhorn o Rook-Ceph para cargas con estado.
- [ ] **Despliegue progresivo:** Flagger o Argo Rollouts para canarios con
  reversión automática guiada por métricas de Mimir.

## Seguridad

- [ ] **Motor de políticas:** Kyverno u OPA Gatekeeper (el plan ya contempla
  Kyverno para verificar firmas de cosign).
- [ ] **Detección en tiempo de ejecución:** Falco para detectar actividad de
  contenedores a nivel de llamadas al sistema, como complemento de Wazuh,
  enfocado en hosts.
- [ ] **Identidad:** Keycloak o Authentik para SSO/OIDC de la API y Grafana.
- [ ] **Cadena de suministro:** Syft y Grype para SBOM; procedencia SLSA con
  GitHub Attestation Actions.

## Entrega y calidad

- [ ] **Análisis de IaC y pre-commit:** hooks de pre-commit, tflint, Checkov y
  análisis de configuración con Trivy.
- [ ] **Actualización de dependencias:** Renovate o Dependabot para charts
  Helm e imágenes (Dependabot ya cubre npm y GitHub Actions).
- [ ] **Pruebas de carga y caos:** k6 como alternativa a Siege, `ab` y JMeter
  en Kubernetes; inyección controlada con herramientas nativas.
- [ ] **Entornos efímeros para PR:** vcluster para crear un entorno de prueba
  por pull request.

## Datos

- [ ] **Migraciones de esquema:** ejecutar Flyway o Liquibase como Jobs de
  Kubernetes (`ToDo.md` solicita migraciones, pero no selecciona herramienta).
- [ ] **Exporters:** Prometheus exporters para MariaDB, MongoDB, Redis y
  RabbitMQ.

## Otros

- [ ] **Experiencia de desarrollo:** Tilt o Skaffold para iterar en Kubernetes;
  Makefile o Taskfile para agrupar comandos habituales.
- [ ] **Documentación:** registros de decisiones arquitectónicas (ADR), por
  ejemplo, RabbitMQ frente a NATS.
