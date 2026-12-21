# Deployment — ContosoUniversity (ASP.NET Core / .NET 10)

This document covers the local setup, build/push pipeline and the AWS EKS deployment for
the ContosoUniversity application (dotnet app1 / ContainerDotnet10). The application is a
plain ASP.NET Core MVC application backed by a SQL Server database (SchoolDB) that the
container reaches through the environment, never through a bundled database.

The image is built from the multi-stage Dockerfile at the repository root; it runs the
.NET 10 ASP.NET Core runtime on port **8080** as a non-root user.

## Prerequisites

System requirements:

- Docker with the Compose plugin (local setup and image builds)
- AWS CLI v2 (`aws`), kubectl and eksctl
- An AWS account with IAM permissions for EKS/ECR (see below)
- An EKS cluster (created with eksctl or the AWS console) — see "AWS EKS cluster setup"
- A reachable SQL Server / RDS instance for SchoolDB (provided separately; the application
  reads its connection string from the environment)
- Internet access to the AWS region you deploy into

IAM permissions needed for the pipeline:

- ECR: create and read repositories, push images
- EKS: read cluster credentials (`aws eks update-kubeconfig`)
- STS: identity lookup (optional, used when deriving the registry URL)

A least-privilege policy is fine; the scripts themselves never embed credentials.

## Local setup with Docker Compose

1. Export the connection string the application needs:

   ```sh
   export ConnectionStrings__SchoolDB="Server=<host>;Database=mssqllocaldb;User Id=<user>;Password=<password>"
   ```

2. Build and start the application (local image, single container):

   ```sh
   docker compose up --build
   ```

3. The application listens on port `8080` (`http://localhost:8080`).

4. `docker compose down` stops and removes the container and its volumes.

The compose file also sets `ASPNETCORE_ENVIRONMENT=Production` and `ASPNETCORE_URLS`
matching the Dockerfile, and mounts named volumes for logs (`app-logs`) and configuration
(`app-config`). No database, queue or cache is bundled — every external service is
reached through environment variables.

## Build and push

Two scripts under `scripts/` build and push the image:

```sh
./scripts/build-push.sh    # Linux / macOS
scripts/build-push.bat     # Windows
```

Both run from the repository root and never change directory. They ask, in order:

1. The registry — **1) AWS ECR (target platform)** or **2) Docker Hub**
2. Only the chosen one's details:
   - AWS ECR: AWS region, the ECR registry URL and the repository name
   - Docker Hub: the username and the password (read without echo on Linux/macOS)
3. The image tag (left empty means `latest`)

Names and tags are sanitized (lower-case, `[^a-z0-9]` runs collapsed to single hyphens,
no hyphen at either end). The project name is read from `$PROJECT_NAME` or asked; the
image name is derived from it.

Build and push steps (AWS ECR flow):

```sh
docker build -f Dockerfile -t <registry-url>/<repository>:<tag> .
aws ecr get-login-password --region <region> | docker login --username AWS --password-stdin <registry-url>
aws ecr describe-repositories --repository-names <repository> --region <region> >/dev/null 2>&1 || \
  aws ecr create-repository --repository-name <repository> --region <region>
docker push <registry-url>/<repository>:<tag>
```

`AWS_REGION` and the repository URL are always prompted for; credentials come from the
environment, never from the repository.

## AWS EKS prerequisites and cluster setup

- AWS CLI and kubectl with credentials configured (`aws configure`)
- eksctl to create the cluster, or an existing EKS cluster

```sh
# create a cluster (example)
exctl create cluster --name contosouniversity --region us-east-1 --nodegroup-name standard-workers --node-type t3a.medium --nodes 2

# convert kubectl to talk to the cluster
aws eks update-kubeconfig --region us-east-1 --name contosouniversity

# check access
kubectl cluster-info
```

Real AWS deployments also need: an AWS Load Balancer Controller for the ALB ingress
(`kubernetes.io/ingress.class: alb`), and an RDS instance (or external SQL Server) that
the application reaches through the connection string.

## Walkthrough of the Kubernetes deployment

The scripts under `scripts/` deploy to EKS with:

```sh
./scripts/deploy-image.sh    # Linux / macOS
scripts/deploy-image.bat     # Windows
```

Both ask for:

1. The AWS region and the EKS cluster name
2. The full image URI (registry and tag, e.g. `<registry>/contosouniversity:1.0.0`)
3. Each environment variable the application's configuration needs — `Urls__TutorialUrl`
   and `Urls__DownloadUrl` (both optional; pressing Enter leaves the image's default)
4. The credential `ConnectionStrings__SchoolDB` (read without echo on Linux/macOS)

The script then:

1. Configures kubectl with `aws eks update-kubeconfig --region <region> --name <cluster>`
2. Checks the cluster: `kubectl cluster-info`
3. Applies `kubernetes/namespace.yaml`
4. Creates (or updates) the `contosouniversity-secrets` Secret
   (`kubectl create secret generic ... --from-literal=ConnectionStrings__SchoolDB=... --dry-run=client -o yaml | kubectl apply -f -`)
   before the Deployment — this is where the connection string lives
5. Replaces the placeholders (`{{IMAGE_URI}}`, `{{Urls__TutorialUrl}}`,
   `{{Urls__DownloadUrl}}`) in `kubernetes/deployment.yaml` with `sed` (pipe delimiter,
   `-i.bak` form, `.bak` files removed)
6. Applies the remaining manifests in order: `deployment.yaml`, `service.yaml`, `ingress.yaml`
7. Waits for the rollout: `kubectl rollout status deployment/contosouniversity -n contosouniversity`
8. Shows `kubectl get pods,svc,ingress -n contosouniversity` and the application's URL
   (the ingress's load-balancer hostname)

Each manifest:

- `namespace.yaml` — the `contosouniversity` namespace (label `name: contosouniversity`).
- `deployment.yaml` — Deployment named `contosouniversity` (replicas 2), selector
  `app: contosouniversity`, one container listening on port 8080. The image comes from
  the deployment's `{{IMAGE_URI}}` placeholder. `ConnectionStrings__SchoolDB` comes from
  the `contosouniversity-secrets` Secret (one key per credential), while
  `Urls__TutorialUrl`/`Urls__DownloadUrl` are plain environment variables with
  placeholder values. Resources: requests `250m` / `512Mi`, limits `500m` / `1Gi`.
  Liveness and readiness probes hit `/health` on port 8080 (HttpGet), with initial
  delays and intervals sized for a fast ASP.NET Core start-up.
- `service.yaml` — `ClusterIP` Service `contosouniversity-service`, port 80 → 8080,
  selector `app: contosouniversity`.
- `ingress.yaml` — ALB ingress `contosouniversity-ingress` for host
  `contosouniversity.example.com`, path `/` (Prefix) → `contosouniversity-service` port 80,
  annotated for AWS: `kubernetes.io/ingress.class: alb` and
  `alb.ingress.kubernetes.io/scheme: internet-facing`.

Rollback instructions on failure are printed at exit:

```sh
kubectl rollout undo deployment/contosouniversity -n contosouniversity
```

## Configuration management and the environment variables

The application's settings are read through ASP.NET Core's environment-variable
configuration provider (`__` maps to `:`):

| Variable | Purpose | Default |
|---|---|---|
| `ConnectionStrings__SchoolDB` | SQL Server connection string (secret) | none — set at runtime |
| `Urls__TutorialUrl` | The "See the tutorial" link on the home page | local-dev URL (appsettings.json) |
| `Urls__DownloadUrl` | The "Download" link on the home page | local-dev URL (appsettings.json) |
| `ASPNETCORE_ENVIRONMENT` | Runtime environment; `Production` in the container | `Production` |
| `ASPNETCORE_URLS` | Kestrel listen URL; `http://+:8080` in the container | `http://+:8080` |
| `DOTNET_RUNNING_IN_CONTAINER` | Set to `true` in the container | `true` |
| `DOTNET_GCHeapHardLimitPercent` | GC cap; 75% of the container memory limit | `75` |

Precedence follows the usual order: `appsettings.json` first, then `appsettings.Production.json`, then environment variables, so the deployment always wins over the image. `Urls__*` variables point at public documentation URLs and are safe as plain `value:` entries in the Deployment; the connection string carries access credentials and is supplied as a Kubernetes Secret (`contosouniversity-secrets`), never as a plain value in the manifest or in source control.

## Security considerations and best practices

- Non-root container: the image runs as the base image's `app` user (`USER $APP_UID`).
- HTTPS: run the ALB with TLS termination (HTTPS) in front of the cluster. The application
  enables HSTS (`UseHsts`) when not in Development. No HTTPS redirection middleware is
  registered today — add `app.UseHttpsRedirection()` if you termination at the edge.
- No credentials in source control: the connection string is a runtime concern (the
  Secret); an empty `SchoolDB` value in `appsettings.json` is the fallback, never a password.
- Security headers: the application does not configure any; the ALB/CloudFront layer is
  the right place to add `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`,
  etc. (or add middleware to the application).
- Authentication/authorization: the application registers no authentication; it is a
  sample CRUD app and should not be exposed without an authentication layer in front
  of it (OIDC at the ALB, or an auth middleware in the app).
- CORS: not configured — the application is same-origin MVC; do not open cross-origin
  access without a deliberate CORS policy.
- Data protection: no data-protection keys are configured; if cookies/tokens need
  protection in the container, bake a persistent key ring into the application or use an
  external store. The in-memory default is container-local.
- Logging: no file logging is configured; logs go to stdout/stderr, which the platform
  collects. Named volumes (`app-logs`, `app-config`) are available for development.

## Troubleshooting

Pod failures:

```sh
kubectl get pods -n contosouniversity
kubectl describe pod <pod-name> -n contosouniversity
kubectl logs <pod-name> -n contosouniversity
```

- `ImagePullBackOff`/`ErrImagePull`: the image tag does not exist in the registry or the
  pull is not authorized — check the ECR URI and repository.
- Probes failing: `/health` returns non-200 — the app crashed or is still starting;
  check logs and tune `initialDelaySeconds`.
- Connection string issues: `ConnectionStrings__SchoolDB` is missing or unparsable —
  verify the Secret entry, not `appsettings.json`.

Service issues:

- `kubectl get svc contosouniversity-service -n contosouniversity` — the selector must
  match `app: contosouniversity`.

Ingress problems:

- The ALB is provisioned asynchronously; `kubectl get ingress contosouniversity-ingress -n contosouniversity`
  shows the host once it is ready. If the ALB never appears, check the AWS Load Balancer
  Controller and its subnet/IAM configuration.

## Scaling and management

Scaling — horizontal autoscaling (CPU-based):

```sh
kubectl autoscale deployment contosouniversity -n contosouniversity --min=2 --max=5 --cpu-percent=70
```

Rolling updates:

```sh
kubectl set image deployment/contosouniversity contosouniversity=<registry>/contosouniversity:<tag> -n contosouniversity
kubectl rollout status deployment/contosouniversity -n contosouniversity
```

Rollback:

```sh
kubectl rollout undo deployment/contosouniversity -n contosouniversity
```

## .NET notes

- **Runtime settings / Kestrel**: the container sets `ASPNETCORE_ENVIRONMENT=Production`
  and `ASPNETCORE_URLS=http://+:8080`, so Kestrel listens on 8080 (never the default 5001).
  To change the port, update `ASPNETCORE_URLS`, the `EXPOSE` line, the compose file, the
  deployment manifest and the probes together. Note: .NET 8+ reads port-only values via
  `ASPNETCORE_HTTP_PORTS`; the Dockerfile keeps `ASPNETCORE_URLS` for every .NET version.
- **Garbage collector**: `DOTNET_GCHeapHardLimitPercent=75` caps the GC at 75% of the
  memory limit from the Deployment (`1Gi`), so the container is unlikely to be OOM-killed
  by a runaway GC.
- **Monitoring**: no Application Insights is wired today. To add it, register
  `AddApplicationInsightsTelemetry` (OpenTelemetry-based) in `Program.cs` and point the
  connection string at an Application Insights resource via environment variable — the app
  reads all configuration from the environment.
- **Health check**: the app serves `/health` on port 8080 from `AddHealthChecks` +
  `MapHealthChecks` (Kestrel; it answers from start-up for the life of the process).
- **ef6**: the app uses Entity Framework 6 (not EF Core) with `SchoolContext`; the
  `SchoolInitializer` runs at startup against the configured connection string.

## Other notes

Signal handling: Kestrel handles `SIGTERM` during shutdown (graceful drain) and the image
uses an exec-form `ENTRYPOINT`, so signals reach the process directly. The compose file
sets `stop_grace_period: 30s` to allow the drain to finish.

