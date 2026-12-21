@echo off & setlocal enabledelayedexpansion

echo ==========================================
echo  Deploy image to AWS EKS
echo ==========================================

set /p AWS_REGION="AWS region: "
set /p CLUSTER_NAME="EKS cluster name: "
set /p IMAGE_URI="Image URI (full path with registry and tag): "
set /p TUTORIAL_URL="Enter value for Urls__TutorialUrl (or Enter to skip): "
set /p DOWNLOAD_URL="Enter value for Urls__DownloadUrl (or Enter to skip): "
set /p CONNECTION_STRING="Enter value for ConnectionStrings__SchoolDB (credential): "

if "!CONNECTION_STRING!"=="" (
  echo ConnectionStrings__SchoolDB is required
  exit /b 1
)

aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (echo Failed to configure kubectl for the EKS cluster & exit /b 1)

kubectl cluster-info
if !ERRORLEVEL! neq 0 (echo kubectl cannot reach the EKS cluster & exit /b 1)

kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (echo Failed to apply namespace.yaml & exit /b 1)

kubectl create secret generic contosouniversity-secrets -n contosouniversity --from-literal=ConnectionStrings__SchoolDB="!CONNECTION_STRING!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (echo Failed to create the contosouniversity-secrets Secret & exit /b 1)

powershell -NoProfile -Command "$f='kubernetes/deployment.yaml'; $c=Get-Content -Raw $f; $c=$c.Replace('{{IMAGE_URI}}','%IMAGE_URI%'); Set-Content -Path $f -Value $c -NoNewline"

if not "!TUTORIAL_URL!"=="" (
  powershell -NoProfile -Command "$f='kubernetes/deployment.yaml'; $c=Get-Content -Raw $f; $c=$c.Replace('{{Urls__TutorialUrl}}','%TUTORIAL_URL%'); Set-Content -Path $f -Value $c -NoNewline"
) else (
  powershell -NoProfile -Command "$f='kubernetes/deployment.yaml'; $c=Get-Content -Raw $f; $c=($c -split \"`r?`n\" | Where-Object { $_ -notmatch 'Urls__TutorialUrl' }) -join \"`r`n\"; Set-Content -Path $f -Value $c -NoNewline"
)

if not "!DOWNLOAD_URL!"=="" (
  powershell -NoProfile -Command "$f='kubernetes/deployment.yaml'; $c=Get-Content -Raw $f; $c=$c.Replace('{{Urls__DownloadUrl}}','%DOWNLOAD_URL%'); Set-Content -Path $f -Value $c -NoNewline"
) else (
  powershell -NoProfile -Command "$f='kubernetes/deployment.yaml'; $c=Get-Content -Raw $f; $c=($c -split \"`r?`n\" | Where-Object { $_ -notmatch 'Urls__DownloadUrl' }) -join \"`r`n\"; Set-Content -Path $f -Value $c -NoNewline"
)

kubectl apply -f kubernetes/deployment.yaml
if !ERRORLEVEL! neq 0 (echo Failed to apply deployment.yaml & exit /b 1)

kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (echo Failed to apply service.yaml & exit /b 1)

kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (echo Failed to apply ingress.yaml & exit /b 1)

kubectl rollout status deployment/contosouniversity -n contosouniversity
if !ERRORLEVEL! neq 0 (echo Rollout did not finish & exit /b 1)

kubectl get pods,svc,ingress -n contosouniversity

powershell -NoProfile -Command "kubectl get ingress contosouniversity-ingress -n contosouniversity -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'" > "%TEMP%\deploy-image-host.txt"
set /p APP_HOST=< "%TEMP%\deploy-image-host.txt"
del "%TEMP%\deploy-image-host.txt" 2>nul
if "!APP_HOST!"=="" (
  echo Application URL not ready yet
) else (
  echo Application host !APP_HOST!
)

echo To roll back to the previous revision
echo kubectl rollout undo deployment/contosouniversity -n contosouniversity
