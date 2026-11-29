# Resultados de rendimiento: Kubernetes local

## Entorno y método

- Fecha: 16/11/2026.
- Host: Linux Mint 22.3, Docker Engine 29.10.0.
- Clúster: Minikube 1.39.0, Kubernetes 1.37.2; un nodo con 2 vCPU y 6 GiB.
- Aplicación: API con tres réplicas, web con dos réplicas, MariaDB, MongoDB,
  Redis y el Collector. Todas las réplicas comparten el mismo host y nodo.
- Ruta medida: `kubectl port-forward` → Service web → Nginx → Service API →
  Redis o MariaDB.
- Herramienta: `deploy/scripts/benchmark.py`, Python estándar, sin servicios
  externos. Cada respuesta se valida como HTTP 200 con 10 productos.

El benchmark limpia Redis antes de cada una de 10 solicitudes frías
secuenciales y verifica que la respuesta indique `cache miss`. Luego envía 100
solicitudes con caché caliente y concurrencia 5, y verifica que todas indiquen
`cache hit`. Las latencias incluyen el costo del `port-forward`.

Para repetir la medición, inicia el port-forward en una terminal:

```bash
kubectl -n store port-forward --address 127.0.0.1 service/web 8080:80
```

Y en otra terminal, desde la raíz del repositorio:

```bash
python3 deploy/scripts/benchmark.py --url http://127.0.0.1:8080
```

## Medición realizada

| Escenario | Muestras | Concurrencia | p50 | p95 | p99 | Máximo |
|---|---:|---:|---:|---:|---:|---:|
| Caché fría, consulta MariaDB | 10 | 1 | 10.18 ms | 20.51 ms | 20.51 ms | 20.51 ms |
| Caché caliente, Redis | 100 | 5 | 15.99 ms | 65.99 ms | 157.76 ms | 158.98 ms |

Durante el escenario caliente se observaron 196.09 solicitudes/s y 100/100
respuestas atendidas desde caché. La p95 de la muestra fría coincide con el
máximo porque solo se tomaron 10 muestras. La ejecución caliente fue
concurrente, por lo que su latencia no debe compararse directamente con la
medición fría secuencial.

### Repetición con Wazuh local activo

El 26/11/2026 se repitió la medición después de desplegar Wazuh 4.14.11 en el
mismo Minikube de un nodo. Se mantuvieron detenidos Compose y LGTM; la tienda
conservó tres réplicas API y dos web. La ruta siguió pasando por
`kubectl port-forward`.

| Escenario | Muestras | Concurrencia | p50 | p95 | p99 | Máximo |
|---|---:|---:|---:|---:|---:|---:|
| Caché fría, consulta MariaDB | 10 | 1 | 6.77 ms | 18.00 ms | 18.00 ms | 18.00 ms |
| Caché caliente, Redis | 100 | 5 | 9.35 ms | 17.13 ms | 24.52 ms | 26.46 ms |

Se observaron 443.20 solicitudes/s y 100/100 aciertos de caché en la muestra
caliente; la media fría fue 8.75 ms. Al terminar, el contenedor Minikube
utilizaba aproximadamente 3.97 GiB de su límite de 6 GiB y el host mostraba
4.9 GiB de memoria disponible. Son observaciones puntuales, no una prueba
sostenida ni garantía de capacidad. La variación frente a la medición anterior
no demuestra una mejora: cambian el estado de caché, la carga de fondo y el
momento de ejecución.

### Repetición con Wazuh y LGTM activos

El 26/11/2026 se volvió a medir con Wazuh y el stack LGTM activos en el mismo
equipo; LGTM tiene un límite Docker de 2 GiB y cada manager Wazuh solicita
768 MiB y tiene límite de 1 GiB. La tienda conservó tres réplicas API y dos
web. El port-forward y la metodología fueron los mismos.

| Escenario | Muestras | Concurrencia | p50 | p95 | p99 | Máximo |
|---|---:|---:|---:|---:|---:|---:|
| Caché fría, consulta MariaDB | 10 | 1 | 6.00 ms | 8.89 ms | 8.89 ms | 8.89 ms |
| Caché caliente, Redis | 100 | 5 | 9.16 ms | 16.53 ms | 17.93 ms | 20.04 ms |

Se observaron 484.02 solicitudes/s, 100/100 aciertos de caché y una media fría
de 6.17 ms. Después de la prueba, Minikube usaba aproximadamente 4.08 GiB de
su límite de 6 GiB, LGTM 580 MiB de su límite de 2 GiB y el host mostraba
5.6 GiB disponibles. Son mediciones puntuales; no se deben interpretar como
capacidad garantizada ni como una comparación controlada.

### Repetición posterior al endurecimiento (tres ejecuciones)

El 26/11/2026 se ejecutó el benchmark tres veces consecutivas con Minikube,
Wazuh y LGTM activos, después de deshabilitar el autoinicio de las tres VM
K3s apagadas y aplicar el endurecimiento de tokens ServiceAccount. Cada
ejecución mantuvo la ruta, 10 solicitudes frías y 100 calientes con concurrencia
5. Se reportan medianas y rangos entre ejecuciones; no son intervalos de
confianza.

| Escenario | Ejecuciones | p50 mediana (rango) | p95 mediana (rango) | p99 mediana (rango) |
|---|---:|---:|---:|---:|
| Caché fría, consulta MariaDB | 3 × 10 | 4.85 ms (4.73–7.59) | 9.27 ms (8.76–10.82) | 9.27 ms (8.76–10.82) |
| Caché caliente, Redis | 3 × 100 | 9.49 ms (7.83–10.06) | 16.64 ms (16.62–17.80) | 21.99 ms (20.98–23.38) |

Cada ejecución caliente obtuvo 100/100 aciertos de caché. El throughput
mediano fue 475.08 solicitudes/s (rango: 463.85–529.21); la media de p50 fría
entre las ejecuciones fue 6.23 ms. Después de medir, Docker reportó Minikube
en 4.806 GiB/6 GiB, LGTM en 1018 MiB/2 GiB y 6.7 GiB disponibles en el host.
Es una lectura puntual posterior a la carga, no un límite seguro de capacidad
ni una garantía de estabilidad.

### Repetición con ACL de Redis activas (tres ejecuciones)

Después de exigir autenticación y limitar el usuario de Redis al prefijo de
claves del catálogo, el 26/11/2026 se repitió el benchmark tres veces con
Wazuh y LGTM activos. Cada ejecución mantuvo la misma ruta, muestras y
concurrencia. Se reportan medianas y rangos entre ejecuciones.

| Escenario | Ejecuciones | p50 mediana (rango) | p95 mediana (rango) | p99 mediana (rango) |
|---|---:|---:|---:|---:|
| Caché fría, consulta MariaDB | 3 × 10 | 7.26 ms (5.58–7.61) | 17.44 ms (8.70–18.60) | 17.44 ms (8.70–18.60) |
| Caché caliente, Redis autenticado | 3 × 100 | 10.64 ms (9.58–12.17) | 26.22 ms (18.07–31.38) | 28.89 ms (22.74–40.67) |

Las tres ejecuciones calientes tuvieron 100/100 aciertos; el throughput
mediano fue 427.97 solicitudes/s (rango: 346.76–432.54). La dispersión es
mayor que en la tanda anterior y no permite atribuir causalidad a la ACL: las
ejecuciones son cortas y el entorno comparte CPU con los servicios de
observabilidad y seguridad. Después de medir, Docker reportó Minikube en
4.341 GiB/6 GiB, LGTM en 1.03 GiB/2 GiB y 6.7 GiB disponibles en el host.

## Alcance

Es una medición inicial reproducible de una sola ejecución para validar el
recorrido local; no es una comparación antes/después, una prueba sostenida ni
un compromiso de capacidad o disponibilidad. El host, Docker, Minikube, el
`port-forward` y el número reducido de muestras influyen en los resultados.
No representa un clúster multinodo ni una prueba desde otra computadora. Para
un informe final más robusto, repite el benchmark varias veces, conserva la
configuración y reporta la dispersión junto con el uso de CPU y memoria.
