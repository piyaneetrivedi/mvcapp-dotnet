# ContosMVC Deployment (AWS EKS)

ContosMVC (the `ContosoUniversity` project in this repository) is an ASP.NET MVC 5 web application targeting **.NET Framework v4.5.2**, hosted on IIS. It is a **Windows** application. It is containerized for deployment to **AWS EKS**.

> **Windows container note.** The base runtime image that this job produces is `mcr.microsoft.com/dotnet/aspnet:10.0`, a Linux .NET 10 image. It does not contain the .NET Framework 4.5.2 shared framework or IIS that this application requires, so the container cannot execute the application as specified. To actually serve the application, use a Windows Server (IIS) runtime image that matches the build stage (below). See "Windows Server base image and host OS" below.

## Prerequisites

### System requirements
- Windows 10/11 or a Linux x64 machine with:
  - Docker (with a Windows-capable build daemon for this project, or Docker Desktop)
  - The .NET SDK (for reference). The application targets .NET Framework 4.5.2 and is built with MSBuild inside the container build stage.
- AWS: AWS CLI v2 with credentials configured (`aws configure`), with permissions for ECR and EKS (see below).
- kubectl (must match the AWS EKS cluster version).
- eksctl (optional; only needed to create the EKS cluster).
- Network access to nuget.org (package restore during the image build).

### AWS EKS prerequisites
- An AWS account with **IAM permissions** to:
  - `ecr:*` (describe, create, get-login-password, push) - `AmazonEC2ContainerRegistryPowerUser` or `AmazonEC2ContainerRegistryFullAccess`;
  - `eks:*` (describe/update-kubeconfig) - `AmazonEKSClusterPolicy` attachment for the cluster you want to deploy to, and IAM-authenticated kubectl access;
  - `codebuild:...` / `emr:...` are not needed; `iam:PassRole`, `ec2:DescribeImages` etc. only if you create the cluster with eksctl or `aws eks`;
  - the typical minimum is `AmazonEKSFullAccess`, `AmazonEC2ContainerRegistryFullAccess`, plus the equivalent of `arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryAccountLevelPermissions` for repository-scoped access.
- An EKS **cluster** (e.g. created with eksctl or the EKS console). **Windows node pool** - see "Windows node pool" below - since the application is a Windows/IIS app.

## Local setup with Docker Compose

```bash
# from the repository root, with these set in the shell environment:
#   DATABASE_SERVER, DATABASE_NAME, DATABASE_USERNAME, DATABASE_PASSWORD
export DATABASE_SERVER='your-sql-server-instance-or-dns'
export DATABASE_NAME='ContosoUniversity'
export DATABASE_USERNAME='contosmvc'
export DATABASE_PASSWORD='changeme'

docker compose up --build
```

- The compose service is `contosmvc` (the image `contosmvc:latest`, built from the repository root).
- The port mapping is `8080:8080` (matching the Dockerfile's `EXPOSE 8080` and `ASPNETCORE_URLS=http://+:8080`).
- A named volume `app-data` is mounted at `/app/data` for the application data folder.
- Compose does **not** provision a database - the database is external. Set the variables above in the shell before running `docker compose`.

> Note: this file describes a local development setup. Credentials are never written into `docker-compose.yml` - they are read from the shell (`${DATABASE_SERVER:?set DATABASE_SERVER}` style) and fail loudly if unset.

## Build and push

`scripts/build-push.sh` (and `scripts/build-push.bat`) build the image and push it, asking for the registry choice first (1 = AWS ECR, the target platform, 2 = Docker Hub), then that registry's details, then the image tag (empty = `latest`), then the full image name is built and the image is pushed.

```bash
./scripts/build-push.sh          # (macOS / Linux)
scripts\build-push.bat           # (Windows)
```

For the AWS ECR path the script:
- logs in with `aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $REGISTRY_URL`,
- creates the ECR repository when it is missing (`aws ecr describe-repositories ... || aws ecr create-repository ...`),
- builds with `docker build -f Dockerfile -t <registry>/contosmvc:<tag> .` and pushes with `docker push`.

Both scripts require `docker` and the `aws` CLI, and are runnable from the repository root.

## Kubernetes / EKS deployment

`scripts/deploy-image.sh` and `scripts/deploy-image.bat` deploy the built image to the target EKS cluster. They:

1. ask for the **AWS region** and **EKS cluster name**, the **image URI** (registry + repository + tag, e.g. `<account>.dkr.ecr.<region>.amazonaws.com/contosmvc:v1`), and the environment values `DATABASE_SERVER`, `DATABASE_NAME`, `DATABASE_USERNAME` (secret `DATABASE_PASSWORD` is asked for separately);
2. configure kubectl with `aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME` and check the connection with `kubectl cluster-info`;
3. apply `kubernetes/namespace.yaml`, then create the Secret `contosmvc-secrets` (`kubectl create secret generic contosmvc-secrets -n contosmvc --from-literal=DATABASE_PASSWORD="$VALUE" --dry-run=client -o yaml | kubectl apply -f -`), then apply `kubernetes/deployment.yaml`, `kubernetes/service.yaml` and `kubernetes/ingress.yaml` in that order;
4. wait with `kubectl rollout status deployment/contosmvc -n contosmvc`, show `kubectl get pods,svc,ingress -n contosmvc` and the application URL from the ingress;
5. on failure print troubleshooting and rollback instructions (`kubectl rollout undo deployment/contosmvc -n contosmvc`).

The application has **no health endpoint** and none is added to it; Kubernetes readiness/liveness probes are `tcpSocket` probes on the container port (8080). An `httpGet` probe can be swapped in only if a real health endpoint is added to the application by the team.

### Manifests
- `kubernetes/namespace.yaml` - the `contosmvc` namespace with label `name: contosmvc` (`{{NAMESPACE}}` placeholder filled by the deploy script).
- `kubernetes/deployment.yaml` - `contosmvc` Deployment, 2 replicas, image `{{IMAGE_URI}}` (a quoted placeholder, filled by the deploy script), one container named `contosmvc` on port 8080, labels `app: contosmvc`, a selector matching those labels, resources (`requests` 250m cpu / 512Mi memory; `limits` 500m cpu / 1Gi memory), env `DATABASE_SERVER`, `DATABASE_NAME`, `DATABASE_USERNAME`, and `DATABASE_PASSWORD` from Secret `contosmvc-secrets` (`valueFrom.secretKeyRef`), tcpSocket liveness/readiness probes, and a Windows node selector (`kubernetes.io/os: windows`).
- `kubernetes/service.yaml` - `contosmvc-service` ClusterIP, port **80** to the container port (8080), selector `app: contosmvc`.
- `kubernetes/ingress.yaml` - `contosmvc-ingress`, AWS Load Balancer Controller annotations (`kubernetes.io/ingress.class: alb`, `alb.ingress.kubernetes.io/scheme: internet-facing`), rule for host `contosmvc.example.com` (path `/`, `Prefix`) to the service on port 80.

### Installing the / re-applying
`scripts/deploy-image.sh` renders every `{{...}}` placeholder (`{{IMAGE_URI}}`, `{{NAMESPACE}}` and the env values) with `sed -i.bak` and immediately removes each `.bak` copy, then applies the manifests in the order above. Re-running the same script updates the deployment (kubectl apply is idempotent).

## Windows Server base image and host OS

- The **build stage** uses `mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022` - Windows Server 2022 LTSC carrying the .NET Framework 4.8 SDK. Windows Server 2022 is the latest LTSC image compatible with the .NET Framework 4.5.x stack this project targets (4.5.2 builds/runs on Windows Server 2022).
- The **runtime stage** is `mcr.microsoft.com/dotnet/aspnet:10.0`, the base image the job names. It is a Linux .NET 10 runtime image and **does not** contain the .NET Framework 4.5.2 shared framework or IIS. The app cannot run on it. To serve the app you must point the deployment at a Windows Server 2022 LTSC base image that carries IIS and .NET Framework 4.8 (`mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022` for build; `mcr.microsoft.com/dotnet/aspnet:...` is not suitable as the runtime), and set `ASPNETCORE_URLS` / port 80 (the app does not listen on 8080).
- **Host OS match.** Windows Server containers require the host OS to match the Windows Server image version. A Windows Server 2022 container will not start on a host with a different major Windows Server version.
- **Licensing.** Windows Server container images carry the same license as the Windows Server datacenter product: deploying Windows containers in a production environment requires a valid Windows Server license for the host (or the host counts as licenced by your existing subscription). Check the license terms before deploying to production; Microsoft does not grant a "server datacenter" free lunch to Windows-server containers.
- **Windows node pool.** Because the runtime image is a Windows image, the EKS cluster needs a Windows node pool (`kubernetes.io/os: windows`). Configure that pool in `eksctl` (e.g. `--nodes 2 --node-type t3a.large --spot` with Windows-compatible instance types) and add the `kubernetes.io/os: windows` node selector to the deployment (already present in `kubernetes/deployment.yaml`).

## Configuration management

Configuration is supplied by environment variables (and, for the credential, the Kubernetes Secret `contosmvc-secrets`). There are no configuration files to mount: the application is configured in-process/IIS-style.

| Variable | Source | Notes |
| --- | --- | --- |
| `DATABASE_SERVER` | `{{DATABASE_SERVER}}` / compose `${DATABASE_SERVER:?set DATABASE_SERVER}` | SQL Server instance or DNS name (required at runtime). |
| `DATABASE_NAME` | `{{DATABASE_NAME}}` / `${DATABASE_NAME:?set DATABASE_NAME}` | Database name. |
| `DATABASE_USERNAME` | `{{DATABASE_USERNAME}}` / `${DATABASE_USERNAME:?set DATABASE_USERNAME}` | Database user. |
| `DATABASE_PASSWORD` | **Secret** `contosmvc-secrets` key `DATABASE_PASSWORD` | Credential - never placed in the manifests. |

The app is an IIS-hosted .NET Framework app and does not read Kubernetes-style configuration maps; the env vars above are passed into the container so a proper IIS/Web.config-based connection string can be constructed. Replace placeholder values in the deploy scripts (and in `docker-compose.yml` values via the environment of the shell that runs compose).

## Security considerations and best practices
- **Secrets.** `DATABASE_PASSWORD` lives only in the `contosmvc-secrets` Kubernetes Secret (never in the manifests, the compose file or DEPLOYMENT.md). The deploy script asks for it without echoing it (`read -s` in bash; `Read-Host -AsSecureString` in the .bat) and creates the Secret before applying the deployment.
- **Least privilege.** Grant the ECR/EKS permissions above, restrict the EKS cluster network policy to the database, and rotate the secret regularly.
- **Non-root.** The runtime stage declares a numeric non-root user (`USER 1654`). Windows containers do not support arbitrary non-root users; the container impersonates the app pool identity at runtime.
- **Image.** The build stage uses only published Microsoft images and no stray tooling. The runtime stage installs no extra packages (no curl/wget/apt).
- **Health.** No health endpoint is added to the application; Kubernetes' probes observe the container only.
- **Images in ECR.** Pull through ECR with the cluster's execution role (IRSA) so `kubectl`-driven builds do not require long-lived cluster credentials in CI.

## Troubleshooting

**Pods failing / not starting.**
- `kubectl get pods -n contosmvc` - wait for `Running`/`Ready`. `ErrImagePull` means the image URI or registry access is wrong; `CrashLoopBackOff` means the app exited. `ErrImagePull` on a Windows deployment usually means the image is Linux or the registry access denied (see "Windows node pool").
- `kubectl describe deployment contosmvc -n contosmvc` - look at the `Indicators` and the container's `State` events.
- `kubectl logs <pod> -n contosmvc` - read the app log (the app has no application-level health endpoint; app logs come from IIS and are not collected by Kubernetes).
- `kubectl describe pod <pod> -n contosmvc` - read the `Events` section for the reason the container crashed (e.g. missing `DATABASE_SERVER`).

**Service issues.** `kubectl get svc contosmvc-service -n contosmvc` shows the ClusterIP. `kubectl describe svc contosmvc-service -n contosmvc` shows which ports/targets are wired. The service listens on port 80 and forwards to port 8080; the app is expected to listen on 8080 - if the deploy targets a Windows IIS runtime, the app listens on 80 instead (see the Windows note).

**Ingress problems.** `kubectl get ingress contosmvc-ingress -n contosmvc` shows the ingress host. With the AWS Load Balancer Controller, `kubectl describe ingress contosmvc-ingress -n contosmvc` shows the ALB it targets. If the ALB has no healthy targets, the ingress returns 503; check the `kubectl describe svc` endpoints.

**Secret missing.** If the deployment crashes with connection errors, re-create the Secret: `kubectl create secret generic contosmvc-secrets -n contosmvc --from-literal=DATABASE_PASSWORD="$VALUE" --dry-run=client -o yaml | kubectl apply -f -` and restart the deployment.

## Scaling and management
- **HPA:** `kubectl autoscale deployment contosmvc --min=2 --max=6 --cpu-percent=70 -n contosmvc` (KEDA scaling can also be clustered on the database). The tcpSocket probes are low-cost and fit a small stack.
- **Rolling updates.** `kubectl set image deployment/contosmvc contosmvc=<new-image-uri> -n contosmvc` or re-run `scripts/deploy-image.sh` with the new image URI. The Deployment has 2 replicas and a RollingUpdate strategy by default, so rollout semantics are preserved.
- **Rollbacks.** `kubectl rollout undo deployment/contosmvc -n contosmvc`. For a failure, the `scripts/deploy-image.sh`/`.bat` prints exactly this command along with the usual troubleshooting commands.
- **Monitoring.** `kubectl get pods,svc,ingress -n contosmvc` and the container logs; the AWS EKS dashboard (CloudWatch metrics) for cluster-level data.

## .NET notes for this project
- **Target framework:** .NET Framework 4.5.2 (ASP.NET MVC 5). It is **not** .NET 10 and cannot run on the Linux runtime in the image.
- **Package manager:** NuGet via `packages.config` (no PackageReference). The build stage restores it with `nuget restore ContosoUniversity.sln` and builds with `msbuild ContosoUniversity.sln /p:Configuration=Release`.
- **Entry point / config:** `Global.asax` (`Application_Start`), configured by `Web.config` (and `Web.Debug.config` / `Web.Release.config` transform for DEBUG vs RELEASE) - not by an `appsettings.json`. There is no `ASPNETCORE_URLS` in this project; that variable exists in the image only as the configured port.
- **Logging interceptor.** `App_Start/FilterConfig.cs`, and the EF interceptors in `DAL`, depend on `Microsoft.ApplicationInsights` - the `ApplicationInsights.config` file exists but has no instrumentation key; telemetry is not enabled.
- **Keep the publish folder in sync** - after changes to `.csproj` or content files, rebuild the image (`scripts/build-push.sh`) before re-deploying.
