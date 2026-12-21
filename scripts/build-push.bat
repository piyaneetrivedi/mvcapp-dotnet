@echo off & setlocal enabledelayedexpansion

echo ==========================================
echo  Build and push Docker image
echo ==========================================

set /p PROJECT_NAME="Enter the project name (default ContosoUniversity): "
if "!PROJECT_NAME!"=="" set "PROJECT_NAME=ContosoUniversity"

set "RAW_NAME=%PROJECT_NAME%"
powershell -NoProfile -Command "$Name = ($env:RAW_NAME -replace '[^a-zA-Z0-9]+','-').ToLower().Trim('-'); if ($Name -eq '') { $Name = 'contosouniversity' }; $Name" > "%TEMP%\build-push-image-name.txt"
set /p IMAGE_NAME=< "%TEMP%\build-push-image-name.txt"
del "%TEMP%\build-push-image-name.txt" 2>nul
if "!IMAGE_NAME!"=="" set "IMAGE_NAME=contosouniversity"

echo Choose a registry
echo 1 AWS ECR (target platform)
echo 2 Docker Hub
set /p REGISTRY_CHOICE="Enter choice (1 or 2): "

if "!REGISTRY_CHOICE!"=="1" (
  set /p AWS_REGION="AWS region (e.g. us-east-1): "
  set /p REGISTRY_URL="ECR registry URL (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com): "
  set /p ECR_REPO="ECR repository name (Enter to use the project name): "
  if "!ECR_REPO!"=="" set "ECR_REPO=!IMAGE_NAME!"
  set "REGISTRY_TYPE=aws"
) else if "!REGISTRY_CHOICE!"=="2" (
  set /p DOCKER_USERNAME="Docker Hub username: "
  set /p DOCKER_PASSWORD="Docker Hub password: "
  set "REGISTRY_TYPE=docker-hub"
) else (
  echo Invalid registry choice
  exit /b 1
)

set /p RAW_TAG="Image tag (Enter for latest): "
set "RAW_TAG_FOR_PS=%RAW_TAG%"
powershell -NoProfile -Command "$Tag = ($env:RAW_TAG_FOR_PS -replace '[^a-zA-Z0-9._-]','-').Trim('-'); if ([string]::IsNullOrWhiteSpace($Tag)) { $Tag = 'latest' }; $Tag" > "%TEMP%\build-push-image-tag.txt"
set /p IMAGE_TAG=< "%TEMP%\build-push-image-tag.txt"
del "%TEMP%\build-push-image-tag.txt" 2>nul
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"

if "!REGISTRY_TYPE!"=="aws" (
  echo Building image
  docker build -f Dockerfile -t "!REGISTRY_URL!/!ECR_REPO!:!IMAGE_TAG!" .
  if !ERRORLEVEL! neq 0 (echo Docker build failed & exit /b 1)
  echo Logging in to AWS ECR
  aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
  if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)
  aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
  if !ERRORLEVEL! neq 0 (echo Creating ECR repository !ECR_REPO! & aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!)
  echo Pushing image
  docker push "!REGISTRY_URL!/!ECR_REPO!:!IMAGE_TAG!"
  if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)
) else (
  echo Building image
  docker build -f Dockerfile -t "!DOCKER_USERNAME!/!IMAGE_NAME!:!IMAGE_TAG!" .
  if !ERRORLEVEL! neq 0 (echo Docker build failed & exit /b 1)
  echo Logging in to Docker Hub
  echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
  if !ERRORLEVEL! neq 0 (echo Docker Hub login failed & exit /b 1)
  echo Pushing image
  docker push "!DOCKER_USERNAME!/!IMAGE_NAME!:!IMAGE_TAG!"
  if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)
)

echo Done
