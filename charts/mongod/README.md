# mongod

![Version: 0.1.1](https://img.shields.io/badge/Version-0.1.1-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 8.0.38-r0](https://img.shields.io/badge/AppVersion-8.0.38--r0-informational?style=flat-square)

A single MongoDB 8.0 mongod on Wolfi, from the minimal ghcr.io/jaturu/mongod image, with persistent storage and a locked down pod.

The image is the minimal `ghcr.io/jaturu/mongod` from
[mongodb-wolfi-docker](https://github.com/Jaturu/mongodb-wolfi-docker): mongod and its libraries,
no shell, running as uid 999. The pod runs with a read only root filesystem, no capabilities and
no service account token. The probes check the port, since the image has no shell to run a
client in.

## Install

```sh
helm install mongod oci://ghcr.io/jaturu/charts/mongod --version 0.1.1 \
  --namespace db --create-namespace
```

or from the Helm repository:

```sh
helm repo add mongodb-wolfi https://jaturu.github.io/mongodb-wolfi-docker
helm install mongod mongodb-wolfi/mongod --version 0.1.1 --namespace db --create-namespace
```

Set `image.tag` to a dated tag such as `8.0.38-r0-20261201`, or `image.digest`, for an image that
never changes. The default follows the newest image of the chart's package version.

## Authentication

mongod starts without authentication unless the root user variables are set. With them, the
first start on an empty volume creates that user with the `root` role, and every start turns
authentication on:

```sh
kubectl -n db create secret generic mongod-root --from-literal=username=admin \
  --from-literal=password="$(openssl rand -base64 24)"
```

```yaml
extraEnv:
  - name: MONGO_INITDB_ROOT_USERNAME
    valueFrom:
      secretKeyRef: {name: mongod-root, key: username}
  - name: MONGO_INITDB_ROOT_PASSWORD
    valueFrom:
      secretKeyRef: {name: mongod-root, key: password}
```

A volume that already holds data keeps its users, so changing the secret later does not change
the password. On an existing install without them, create an admin user, for example through a
port-forward, then turn authentication on:

```sh
kubectl -n db port-forward statefulset/mongod 27017
mongosh mongodb://127.0.0.1:27017/admin --eval 'db.createUser({user: "admin", pwd: passwordPrompt(), roles: ["root"]})'
helm upgrade mongod oci://ghcr.io/jaturu/charts/mongod --reuse-values --set 'extraArgs={--auth}'
```

## Scope

One standalone mongod. Replica sets and sharding are not covered by this chart.

## Requirements

Kubernetes: `>=1.29.0-0`

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| affinity | object | `{}` | Affinity |
| extraArgs | list | `[]` |  |
| extraEnv | list | `[]` | Extra environment variables for the mongod container |
| fullnameOverride | string | `""` | Override the full resource name |
| image.digest | string | `""` | Image digest, used instead of the tag when set, e.g. `sha256:...` |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy |
| image.repository | string | `"ghcr.io/jaturu/mongod"` | Image repository |
| image.tag | string | `""` | Image tag. Defaults to the chart's appVersion, which follows the newest image of that package. Set a dated tag such as `8.0.38-r0-20261201` for one that never changes. |
| imagePullSecrets | list | `[]` | Image pull secrets |
| livenessProbe | object | `{"failureThreshold":6,"periodSeconds":20,"tcpSocket":{"port":"mongodb"}}` | Liveness probe |
| nameOverride | string | `""` | Override the name used in resource names |
| networkPolicy.enabled | bool | `false` | Create a NetworkPolicy that allows ingress to mongod only from the peers below |
| networkPolicy.from | list | `[]` | Allowed ingress peers (`from` entries), such as podSelector or namespaceSelector |
| nodeSelector | object | `{}` | Node selector |
| persistence.accessModes | list | `["ReadWriteOnce"]` | Access modes |
| persistence.annotations | object | `{}` | PersistentVolumeClaim annotations |
| persistence.enabled | bool | `true` | Store data in a PersistentVolumeClaim. Without it, data lives in an emptyDir and is lost with the pod. |
| persistence.size | string | `"10Gi"` | Volume size |
| persistence.storageClass | string | `""` | StorageClass. Empty uses the cluster default. |
| podAnnotations | object | `{}` | Pod annotations |
| podLabels | object | `{}` | Pod labels |
| podSecurityContext | object | `{"fsGroup":999,"fsGroupChangePolicy":"OnRootMismatch","runAsGroup":999,"runAsNonRoot":true,"runAsUser":999,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. The image runs as uid 999. |
| readinessProbe | object | `{"periodSeconds":10,"tcpSocket":{"port":"mongodb"}}` | Readiness probe |
| resources | object | `{"requests":{"cpu":"100m","memory":"512Mi"}}` | Resource requests and limits. With a memory limit, mongod sizes its cache to fit. |
| securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context |
| service.annotations | object | `{}` | Service annotations |
| service.port | int | `27017` | Service port |
| service.type | string | `"ClusterIP"` | Service type |
| serviceAccount.annotations | object | `{}` | ServiceAccount annotations |
| serviceAccount.create | bool | `true` | Create a ServiceAccount |
| serviceAccount.name | string | `""` | ServiceAccount name. Generated from the full name when empty. |
| startupProbe | object | `{"failureThreshold":60,"periodSeconds":5,"tcpSocket":{"port":"mongodb"}}` | Startup probe. The image has no shell, so the probes check the port. |
| terminationGracePeriodSeconds | int | `60` | Seconds mongod gets to shut down cleanly |
| tolerations | list | `[]` | Tolerations |
