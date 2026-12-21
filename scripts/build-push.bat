@echo off
setlocal enabledelayedexpansion

set "PROJECT_NAME=ContosMVC"
set "IMAGE_NAME=contosmvc"

echo ==============================================================
echo  build-push for ContosMVC
echo  image name contosmvc
echo ==============================================================
echo.
echo Step 1 choose a registry
echo   1 AWS ECR (target platform for AWS_EKS)
echo   2 Docker Hub
set /p REGISTRY_CHOICE="Enter 1 or 2: "

set "DOCKER_HUB=false"
set "AWS_REGION="
set "REGISTRY_URL="
set "DOCKER_USERNAME="
set "DOCKER_PASSWORD="

if "!REGISTRY_CHOICE!"=="1" (
  set "DOCKER_HUB=false"
  set /p AWS_REGION="Enter AWS region (e.g. us-east-1): "
  set /p REGISTRY_URL="Enter ECR registry URL (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com): "
) else if "!REGISTRY_CHOICE!"=="2" (
  set "DOCKER_HUB=true"
  set /p DOCKER_USERNAME="Enter Docker Hub namespace (username or organization): "
  set /p DOCKER_PASSWORD="Enter Docker Hub password or access token: "
) else (
  echo Invalid choice. Please enter 1 or 2.
  exit /b 1
)

set "ECR_REPO=!IMAGE_NAME!"

echo.
echo Step 2 image tag
set /p IMAGE_TAG="Enter IMAGE_TAG (leave empty for latest): "
set "SANITIZE_TAG=!IMAGE_TAG!"
powershell -NoProfile -Command "$p = $env:TEMP + '\.tag.tmp'; $s = $env:SANITIZE_TAG; $s = $s.ToLower(); $s = [regex]::Replace($s, '[^a-z0-9_.-]', '-'); $s = [regex]::Replace($s, '^-+|-+$', ''); [IO.File]::WriteAllText($p, $s)"
set /p "IMAGE_TAG=<%TEMP%\.tag.tmp"
del /q "%TEMP%\.tag.tmp" >nul 2>&1
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"

if "!DOCKER_HUB!"=="true" (
  set "FULL_IMAGE_NAME=!DOCKER_USERNAME!/!ECR_REPO!:!IMAGE_TAG!"
) else (
  set "FULL_IMAGE_NAME=!REGISTRY_URL!/!ECR_REPO!:!IMAGE_TAG!"
)

echo.
echo Step 3 build
echo   Building !FULL_IMAGE_NAME!
docker build -f Dockerfile -t "!FULL_IMAGE_NAME!" .
if !ERRORLEVEL! neq 0 (
  echo Docker build failed
  exit /b 1
)

echo.
echo Step 4 log in and push
if "!DOCKER_HUB!"=="true" (
  echo   Logging in to Docker Hub as !DOCKER_USERNAME!
  echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
  if !ERRORLEVEL! neq 0 (
    echo Docker Hub login failed
    exit /b 1
  )
) else (
  echo   Logging in to AWS ECR
  aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
  if !ERRORLEVEL! neq 0 (
    echo ECR login failed
    exit /b 1
  )
  aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
  if !ERRORLEVEL! neq 0 (
    echo Creating ECR repository
    aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
  )
)

echo   Pushing !FULL_IMAGE_NAME!
docker push "!FULL_IMAGE_NAME!"
if !ERRORLEVEL! neq 0 (
  echo Docker push failed
  exit /b 1
)

echo.
echo Done image pushed !FULL_IMAGE_NAME!
