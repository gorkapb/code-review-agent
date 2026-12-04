# Kubernetes (local, kind)

The same stack as `docker-compose.yml` (postgres, redis, migrate, api, worker) as plain manifests.
Files are numbered so `kubectl apply -f k8s/` creates them in order.

## Run it

```sh
kind create cluster --name cra
docker build -t code-review-agent:dev .
kind load docker-image code-review-agent:dev --name cra

cp k8s/secret.env.example k8s/secret.env   # fill in; git-ignored
kubectl apply -f k8s/
kubectl create secret generic app-secrets -n cra --from-env-file=k8s/secret.env

kubectl -n cra wait --for=condition=complete job/migrate --timeout=300s
kubectl -n cra rollout status deploy/api
```

Pods that start before the Secret exists wait in `CreateContainerConfigError` and start on their own once it's created.

## Try it

```sh
kubectl -n cra exec deploy/api -c api -- uv run python scripts/create_tenant.py "My Company"
kubectl -n cra port-forward svc/api 8000:8000

curl -X POST localhost:8000/reviews -H "Authorization: Bearer $KEY" \
  -H 'Content-Type: application/json' -d '{"pr_url":"https://github.com/psf/requests/pull/6710"}'
curl localhost:8000/reviews/$JOB_ID -H "Authorization: Bearer $KEY"
```

## Notes

- `ENV=production` in the ConfigMap, so `API_KEY_PEPPER` is required.
- Compose's `depends_on` is replaced by init containers. The migrate Job waits for postgres. The api and worker wait until `alembic current` reports `(head)`.
- `UV_NO_SYNC=1` stops `uv run` from downloading the dev dependency group each time a container starts.
- The api has 2 replicas, `maxUnavailable: 0`, and a 5 s `preStop` sleep, so a pod that is shutting down leaves the Service before uvicorn stops.
- `port-forward svc/api` connects to a single pod. To see failover, send requests to `http://api:8000` from a pod inside the cluster.
- No persistent storage yet: postgres and redis data are lost when their pods restart.
- To rerun migrations after a schema change, run `kubectl -n cra delete job migrate` and then apply again.
