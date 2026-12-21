#!/bin/bash
set -e
set -o pipefail

PROJECT_NAME="ContosMVC"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=============================================================="
echo " build-push for $PROJECT_NAME (image: $IMAGE_NAME)"
echo "=============================================================="

echo
echo "Step 1: choose a registry"
echo "  1) AWS ECR (target platform for AWS_EKS)"
echo "  2) Docker Hub"
read -p "Enter 1 or 2: " REGISTRY_CHOICE

DOCKER_HUB=false
if [ "$REGISTRY_CHOICE" = "1" ]; then
  echo "Step 2a: AWS ECR details"
  read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
  while [ -z "$AWS_REGION" ]; do
    echo "AWS region is required."
    read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
  done
  read -p "Enter ECR registry URL (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com): " REGISTRY_URL
  while [ -z "$REGISTRY_URL" ]; do
    echo "Registry URL is required."
    read -p "Enter ECR registry URL: " REGISTRY_URL
  done
  ECR_REPO="$IMAGE_NAME"
elif [ "$REGISTRY_CHOICE" = "2" ]; then
  echo "Step 2b: Docker Hub details"
  read -p "Enter Docker Hub namespace (username or organization): " DOCKER_USERNAME
  while [ -z "$DOCKER_USERNAME" ]; do
    echo "Docker Hub username/organization is required."
    read -p "Enter Docker Hub namespace (username or organization): " DOCKER_USERNAME
  done
  read -s -p "Enter Docker Hub password or access token: " DOCKER_PASSWORD
  echo
  REGISTRY_URL=""
  ECR_REPO="$IMAGE_NAME"
  DOCKER_HUB=true
else
  echo "Invalid choice. Please enter 1 or 2."
  exit 1
fi

echo
echo "Step 3: image tag"
read -p "Enter IMAGE_TAG (leave empty for 'latest'): " IMAGE_TAG
IMAGE_TAG="${IMAGE_TAG:-latest}"
IMAGE_TAG=$(echo "$IMAGE_TAG" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9_.-' '-' | sed 's/^-*//;s/-*$//')

if [ "$DOCKER_HUB" = "true" ]; then
  FULL_IMAGE_NAME="$DOCKER_USERNAME/$ECR_REPO:$IMAGE_TAG"
else
  FULL_IMAGE_NAME="$REGISTRY_URL/$ECR_REPO:$IMAGE_TAG"
fi

echo
echo "Step 4: build"
echo "  Building: $FULL_IMAGE_NAME"
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .

echo
echo "Step 5: log in and push"
if [ "$DOCKER_HUB" = "true" ]; then
  echo "  Logging in to Docker Hub ($DOCKER_USERNAME) ..."
  echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin
else
  echo "  Logging in to AWS ECR ($REGISTRY_URL) ..."
  aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$REGISTRY_URL"
  echo "  Ensuring ECR repository exists: $ECR_REPO (region: $AWS_REGION) ..."
  if ! aws ecr describe-repositories --repository-names "$ECR_REPO" --region "$AWS_REGION" >/dev/null 2>&1; then
    echo "  Creating ECR repository: $ECR_REPO ..."
    aws ecr create-repository --repository-name "$ECR_REPO" --region "$AWS_REGION"
  fi
fi

echo "  Pushing: $FULL_IMAGE_NAME"
docker push "$FULL_IMAGE_NAME"

echo
echo "Done. Image pushed: $FULL_IMAGE_NAME"
