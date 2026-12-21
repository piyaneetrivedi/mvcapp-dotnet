@echo off
setlocal enabledelayedexpansion

set "NAMESPACE=contosmvc"
set "SECRET_NAME=contosmvc-secrets"

echo ==============================================================
echo  deploy-image for contosmvc to AWS EKS
echo  namespace contosmvc
echo ==============================================================
echo.
echo Step 1 cloud details
set "AWS_REGION="
:REGION_LOOP
set /p AWS_REGION="Enter AWS region (e.g. us-east-1): "
if "!AWS_REGION!"=="" (echo AWS region is required & goto REGION_LOOP)
set "CLUSTER_NAME="
:CLUSTER_LOOP
set /p CLUSTER_NAME="Enter EKS cluster name: "
if "!CLUSTER_NAME!"=="" (echo Cluster name is required & goto CLUSTER_LOOP)

echo.
echo Step 2 image
set "IMAGE_URI="
:IMAGE_LOOP
set /p IMAGE_URI="Enter image URI (full path with registry and tag): "
if "!IMAGE_URI!"=="" (echo Image URI is required & goto IMAGE_LOOP)

echo.
echo Step 3 environment variables
set /p DATABASE_SERVER="Enter value for DATABASE_SERVER (or press Enter to skip): "
set /p DATABASE_NAME="Enter value for DATABASE_NAME (or press Enter to skip): "
set /p DATABASE_USERNAME="Enter value for DATABASE_USERNAME (or press Enter to skip): "

set "DEPLOY_IMAGE_URI=!IMAGE_URI!"
set "DEPLOY_NAMESPACE=!NAMESPACE!"
set "DEPLOY_DATABASE_SERVER=!DATABASE_SERVER!"
set "DEPLOY_DATABASE_NAME=!DATABASE_NAME!"
set "DEPLOY_DATABASE_USERNAME=!DATABASE_USERNAME!"

echo.
echo Step 4 configure kubectl for the EKS cluster
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
  echo ERROR failed to configure kubectl for cluster !CLUSTER_NAME!
  echo Check the AWS region and cluster name and your AWS credentials then retry
  exit /b 1
)

echo.
echo Step 5 check kubectl connection
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
  echo ERROR cannot reach the Kubernetes cluster
  echo Check the kubeconfig, IAM permissions and cluster status then retry
  exit /b 1
)

echo.
echo Step 6 render manifests
powershell -NoProfile -Command "$files = @('kubernetes/namespace.yaml','kubernetes/deployment.yaml','kubernetes/service.yaml','kubernetes/ingress.yaml'); $ns = $env:DEPLOY_NAMESPACE; $img = $env:DEPLOY_IMAGE_URI; $ds = $env:DEPLOY_DATABASE_SERVER; $dn = $env:DEPLOY_DATABASE_NAME; $du = $env:DEPLOY_DATABASE_USERNAME; foreach ($f in $files) { $c = Get-Content $f -Raw; $c = $c -replace '\{\{IMAGE_URI\}\}', $img -replace '\{\{NAMESPACE\}\}', $ns -replace '\{\{DATABASE_SERVER\}\}', $ds -replace '\{\{DATABASE_NAME\}\}', $dn -replace '\{\{DATABASE_USERNAME\}\}', $du; [System.IO.File]::WriteAllText($f, $c) }"
if !ERRORLEVEL! neq 0 (
  echo ERROR failed to render manifests
  exit /b 1
)

echo.
echo Step 7 apply namespace !NAMESPACE!
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
  echo ERROR failed to apply kubernetes/namespace.yaml
  exit /b 1
)

echo.
echo Step 8 create secret !SECRET_NAME! in !NAMESPACE!
powershell -NoProfile -Command "$sec = Read-Host 'Enter DATABASE_PASSWORD (hidden)' -AsSecureString; $plain = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto([System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)); $yaml = & kubectl create secret generic contosmvc-secrets -n contosmvc --from-literal=DATABASE_PASSWORD=$plain --dry-run=client -o yaml; $yaml | & kubectl apply -f -"
if !ERRORLEVEL! neq 0 (
  echo ERROR failed to create secret !SECRET_NAME! in !NAMESPACE!
  exit /b 1
)

echo.
echo Step 9 apply deployment, service and ingress
kubectl apply -f kubernetes/deployment.yaml
if !ERRORLEVEL! neq 0 (
  echo ERROR failed to apply kubernetes/deployment.yaml
  exit /b 1
)
kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (
  echo ERROR failed to apply kubernetes/service.yaml
  exit /b 1
)
kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (
  echo ERROR failed to apply kubernetes/ingress.yaml
  exit /b 1
)

echo.
echo Step 10 wait for rollout
kubectl rollout status deployment/contosmvc -n contosmvc --timeout=300s
if !ERRORLEVEL! neq 0 (
  echo ERROR rollout of deployment/contosmvc failed
  echo Troubleshooting kubectl describe deployment contosmvc -n contosmvc
  echo Troubleshooting kubectl get pods -n contosmvc
  echo Troubleshooting kubectl logs deployment/contosmvc -n contosmvc
  echo Troubleshooting kubectl describe pod ^<pod-name^> -n contosmvc
  echo Rollback instructions kubectl rollout undo deployment/contosmvc -n contosmvc
  exit /b 1
)

echo.
echo Step 11 show status
kubectl get pods,svc,ingress -n contosmvc

powershell -NoProfile -Command "$h = (kubectl get ingress contosmvc-ingress -n contosmvc -o jsonpath='{.spec.rules[0].host}'); if ($h) { Write-Output ('Application URL: https://' + $h) } else { Write-Output 'ingress host not published yet - check kubectl get ingress contosmvc-ingress -n contosmvc' }"

echo.
echo Deployment complete
