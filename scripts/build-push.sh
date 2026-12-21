#!/bin/bash
# Build and push the ContosoUniversity container image.
# Run from the repository root; the script does not change directory.
set -e
set -o pipefail

echo "============================================"
echo " Build and push Docker image"
echo "============================================"

# 1. Project name (used to derive the image name).
PROJECT_NAME="${PROJECT_NAME:-}"
if [ -z "$PROJECT_NAME" ]; then
  read -p "Enter the project name (default: ContosoUniversity): " PROJECT_NAME
fi
PROJECT_NAME="${PROJECT_NAME:-ContosoUniversity}"

# Sanitize: lower-case, runs of other characters become a single hyphen,
# no hyphen at either end.
IMAGE_NAME="$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')"
if [ -z "$IMAGE_NAME" ]; then
  echo "Error: could not derive a valid image name from '$PROJECT_NAME'" >&2
  exit 1
fi

# 2. Registry choice.
echo
echo "Choose a registry:"
echo "  1) AWS ECR (target platform)"
echo "  2) Docker Hub"
read -p "Enter choice (1 or 2): " REGISTRY_CHOICE

REGISTRY_TYPE=""
if [ "$REGISTRY_CHOICE" = "1" ]; then
  REGISTRY_TYPE="aws"
  echo
  read -p "AWS region (e.g. us-east-1): " AWS_REGION
  read -p "ECR registry URL (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com): " REGISTRY_URL
  read -p "ECR repository name (default: $IMAGE_NAME): " ECR_REPO
  ECR_REPO="${ECR_REPO:-$IMAGE_NAME}"
elif [ "$REGISTRY_CHOICE" = "2" ]; then
  REGISTRY_TYPE="docker-hub"
  echo
  read -p "Docker Hub username: " DOCKER_USERNAME
  read -s -p "Docker Hub password: " DOCKER_PASSWORD
  echo
else
  echo "Error: invalid registry choice '$REGISTRY_CHOICE' (expected 1 or 2)" >&2
  exit 1
fi

# 3. Image tag (left empty means latest).
read -p "Image tag (default: latest): " RAW_TAG
IMAGE_TAG="$(echo "$RAW_TAG" | tr -cs 'A-Za-z0-9._-' '-' | sed 's/^-*//;s/-*$//')"
IMAGE_TAG="${IMAGE_TAG:-latest}"

echo
if [ "$REGISTRY_TYPE" = "aws" ]; then
  FULL_IMAGE_NAME="$REGISTRY_URL/$ECR_REPO:$IMAGE_TAG"
  echo "Building $FULL_IMAGE_NAME"
  docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .

  echo "Logging in to AWS ECR"
  aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$REGISTRY_URL"

  echo "Ensuring ECR repository '$ECR_REPO' exists"
  aws ecr describe-repositories --repository-names "$ECR_REPO" --region "$AWS_REGION" >/dev/null 2>&1 || {
    echo "Creating ECR repository '$ECR_REPO'"
    aws ecr create-repository --repository-name "$ECR_REPO" --region "$AWS_REGION"
  }

  echo "Pushing $FULL_IMAGE_NAME"
  docker push "$FULL_IMAGE_NAME"
else
  FULL_IMAGE_NAME="$DOCKER_USERNAME/$IMAGE_NAME:$IMAGE_TAG"
  echo "Building $FULL_IMAGE_NAME"
  docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .

  echo "Logging in to Docker Hub"
  echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin

  echo "Pushing $FULL_IMAGE_NAME"
  docker push "$FULL_IMAGE_NAME"
fi

echo
echo "Done: $FULL_IMAGE_NAME"
