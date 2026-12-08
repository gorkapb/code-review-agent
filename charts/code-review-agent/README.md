# code-review-agent Helm chart

Installs the whole stack with one command: api, worker, the migration Job, Postgres and Redis.
Every setting is in `values.yaml`. `values-local.yaml` overrides some of them for a local kind cluster.

## Run it (kind)

```sh
kind create cluster --name cra
docker build -t code-review-agent:dev .
kind load docker-image code-review-agent:dev --name cra

cp charts/code-review-agent/secret.env.example charts/code-review-agent/secret.env   # fill in; git-ignored
kubectl create namespace cra
kubectl -n cra create secret generic app-secrets --from-env-file=charts/code-review-agent/secret.env

helm dependency build charts/code-review-agent
helm install cra charts/code-review-agent -n cra -f charts/code-review-agent/values-local.yaml --timeout 10m
```

On a new cluster most of the install time goes to pulling `postgres:17` (minutes on a slow link).
To skip the pull, run `docker pull postgres:17 redis:7` and then `kind load docker-image postgres:17 redis:7 --name cra`.

Do **not** pass `--wait` to `helm install`. Helm would wait for the api to become ready, the api waits for the migrations, and the migrations run as a post-install hook only after the wait finishes, so the install hangs until it times out.
`helm upgrade --wait` is fine.

## Try it

```sh
kubectl -n cra exec deploy/cra-code-review-agent-api -c api -- uv run python scripts/create_tenant.py "My Company"
kubectl -n cra port-forward svc/cra-code-review-agent-api 8000:8000

curl -X POST localhost:8000/reviews -H "Authorization: Bearer $KEY" \
  -H 'Content-Type: application/json' -d '{"pr_url":"https://github.com/psf/requests/pull/6710"}'
curl localhost:8000/reviews/$JOB_ID -H "Authorization: Bearer $KEY"
```

## Change a setting

```sh
helm upgrade cra charts/code-review-agent -n cra -f charts/code-review-agent/values-local.yaml \
  --set env.LOG_LEVEL=INFO --wait
kubectl -n cra rollout status deploy/cra-code-review-agent-api
```

## Values

| Key | Default | |
|---|---|---|
| `image.repository` / `image.tag` / `image.pullPolicy` | `code-review-agent` / `dev` / `IfNotPresent` | Used by the api, worker and migrate containers |
| `existingSecret` | `app-secrets` | Secret with the keys listed in `secret.env.example`. The chart does not create it |
| `env` | `ENV`, `LOG_LEVEL`, `UV_NO_SYNC` | Plain environment values. Changing one rolls the pods |
| `api.replicaCount` / `worker.replicaCount` | `2` / `1` | |
| `api.resources` / `worker.resources` / `migrations.resources` | see `values.yaml` | |
| `api.strategy`, `api.preStopSleepSeconds` | `maxUnavailable: 0`, `5` | Rolling upgrades that fail no requests |
| `ingress.enabled` | `false` | Plus `className`, `annotations`, `hosts`, `tls` |
| `postgres.enabled` / `redis.enabled` | `true` | When `false`, put `DATABASE_URL` / `REDIS_URL` in the Secret |
| `postgres.*` / `redis.*` | | Passed through to the [groundhog2k](https://github.com/groundhog2k/helm-charts) charts |

## Notes

- **Dependencies.** Postgres and Redis come from groundhog2k's charts, which are maintained and use the official images. The Bitnami charts were not used because Bitnami's free charts and images stopped getting updates in 2025. Versions are pinned in `Chart.yaml` and `Chart.lock`. The `.tgz` files are git-ignored, so run `helm dependency build` to restore them.
- **Connection strings.** `DATABASE_URL` and `REDIS_URL` are built from the dependency Service names (`<release>-postgres`, `<release>-redis`). The password stays in the Secret: `DATABASE_URL` uses `$(POSTGRES_PASSWORD)`, which Kubernetes fills in when the container starts. The password must therefore be URL-safe.
- **Renaming the Secret.** If you change `existingSecret`, also change `postgres.settings.existingSecret` and the `secretKeyRef` in `postgres.env`. Helm does not template a dependency's values.
- **Migrations.** The migration Job is a `post-install,pre-upgrade` hook. It is not `pre-install` because the database does not exist before the first install. It runs before every upgrade, while the old pods keep serving. The api and worker wait in an init container until `alembic current` reports `(head)`.
- **Zero-downtime upgrades.** The api has 2 replicas, `maxUnavailable: 0` and a 5 s `preStop` sleep, so a pod that is shutting down leaves the Service before uvicorn stops. Old pods report exit code 143 (SIGTERM) after a clean shutdown.
- **Persistence.** With the default values, Postgres and Redis keep their data in an `emptyDir`. `values-local.yaml` gives Postgres a 1Gi PVC, which uses kind's local-path provisioner.
