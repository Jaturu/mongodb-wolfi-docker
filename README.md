# mongodb-wolfi-docker

Container images and a Helm chart for MongoDB 8.0 and 9.0 `mongod` on [Wolfi](https://wolfi.dev).
The images are assembled with [apko](https://github.com/chainguard-dev/apko) from Wolfi's packages
and the `mongod-8.0` and `mongod-9.0` apks built from source in
[mongodb-wolfi](https://github.com/Jaturu/mongodb-wolfi), which also publishes its tests.

## Images

`ghcr.io/jaturu/mongod`, for x86_64 and aarch64:

| Tag | Contents |
| --- | --- |
| `8.0.38-r0-20261201` | mongod and the libraries it needs. No shell, no package manager. Never moves. |
| `8.0.38-r0-20261201-dev` | the same plus busybox and apk. Never moves. |
| `8.0.38-r0`, `8.0` | the newest build of that package, or of 8.0. Moves. |
| `8.0.38-r0-dev`, `8.0-dev` | the same for the -dev variant. Moves. |
| `9.0.8-r0`, `9.0`, `9.0-dev` | the same tags for MongoDB 9.0. |

The first part is the apk's version, the date is the UTC day the image was built. A second build
on the same day gets `.1` after the date. Use a dated tag or a digest when the image must never
change. Each MongoDB line has its own tags, so `8.0` never moves to 9.0.

Both run as uid 999 with data in `/data/db`:

```sh
docker run -d -p 27017:27017 -v mongo-data:/data/db ghcr.io/jaturu/mongod:8.0
```

The entrypoint is `mongod-entrypoint`, which runs mongod with the arguments given. Arguments replace
the default `--bind_ip_all --dbpath /data/db`.

To start with access control, set `MONGO_INITDB_ROOT_USERNAME` and `MONGO_INITDB_ROOT_PASSWORD`,
or the `_FILE` variants for a mounted secret, as with the official mongo image. On an empty data
directory the first start creates that user with the `root` role, and every start with them set
adds `--auth`:

```sh
docker run -d -p 27017:27017 -v mongo-data:/data/db \
  -v "$PWD/root-password:/run/secrets/mongo-root:ro" \
  -e MONGO_INITDB_ROOT_USERNAME=admin -e MONGO_INITDB_ROOT_PASSWORD_FILE=/run/secrets/mongo-root \
  ghcr.io/jaturu/mongod:8.0
```

The password file must be readable by uid 999. There is no `/docker-entrypoint-initdb.d`, since
the minimal image has no shell to run scripts.

### Client image

`ghcr.io/jaturu/mongosh` holds mongosh, built from source in mongodb-wolfi, and Wolfi's
`mongo-tools` (mongodump, mongorestore, mongoexport, mongoimport, mongostat, mongotop,
mongofiles). No server. It runs as uid 65532, and the entrypoint is `mongosh`. Tags follow the same
scheme with mongosh's version, such as `2.14.3-r0-20261201`, `2.14.3-r0` and `2.14`, each with a
`-dev` variant that adds busybox and apk for scripts.

```sh
docker run --rm -it ghcr.io/jaturu/mongosh:2.14 mongodb://mongod.example:27017
docker run --rm --entrypoint mongodump ghcr.io/jaturu/mongosh:2.14 --uri mongodb://mongod.example:27017 --archive > backup.archive
```

Client-side field level encryption and Queryable Encryption are not available in this mongosh,
since Wolfi has no libmongocrypt package.

## When images are built

Images are built only when mongodb-wolfi releases a new package (checked once a day), when an
image's configuration here changes, or by hand for an exception rebuild. They are never rebuilt
on a schedule. Every build is smoke tested on both architectures first: the mongod image takes
writes and reads, and the client image runs mongosh and a mongodump and mongorestore round trip
against the published mongod image. A daily rescan checks the newest images and the package
SBOMs against current vulnerability data and opens an issue when a fixable High or Critical
finding appears.

Each build is a release in this repository with the image digests and a lock file listing every
package in each image at its exact version. Images are signed with cosign, keyless:

```sh
cosign verify ghcr.io/jaturu/mongod:8.0 \
  --certificate-identity-regexp '^https://github.com/Jaturu/mongodb-wolfi-docker/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Helm chart

`charts/mongod` runs one standalone mongod from the minimal image, with a PersistentVolumeClaim,
a read only root filesystem and no service account token. Its README covers the values and how
to turn on authentication.

From the OCI registry:

```sh
helm install mongod oci://ghcr.io/jaturu/charts/mongod --namespace db --create-namespace
```

or from the Helm repository:

```sh
helm repo add mongodb-wolfi https://jaturu.github.io/mongodb-wolfi-docker
helm install mongod mongodb-wolfi/mongod --namespace db --create-namespace
```

The chart has its own workflow and versions. Chart changes run lint, template unit tests,
kubeconform and an install test on kind. A new chart version becomes a GitHub release, goes into
the Helm repository's index on GitHub Pages, and is pushed to the registry and signed.
Chart releases never rebuild the images, and image changes never touch the chart.

## Build locally

Needs Docker and Python 3. `./images.sh <version> test` builds both variants for the host's
architecture from the published apk repository and runs the smoke test. `make test-all` runs
the chart checks and needs helm with the helm-unittest plugin, kubeconform, helm-docs and
shellcheck.

## License

The configuration, scripts and workflows are under the Apache License 2.0 in `LICENSE`. MongoDB
itself is under the Server Side Public License (SSPL) v1, and the images carry its license text.
