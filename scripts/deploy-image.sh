#!/bin/bash
set -e
set -o pipefail

NAMESPACE="contosmvc"
APP_NAME="contosmvc"
DEPLOYMENT="deployment/$APP_NAME"
SERVICE_NAME="$APP_NAME-service"
INGRESS_NAME="$APP_NAME-ingress"
SECRET_NAME="$APP_NAME-secrets"

echo "=============================================================="
echo " deploy-image: $APP_NAME to AWS EKS"
echo "=============================================================="

echo
echo "Step 1: cloud details"
read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
while [ -z "$AWS_REGION" ]; do
  echo "AWS region is required."
  read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION
done
read -p "Enter EKS cluster name: " CLUSTER_NAME
while [ -z "$CLUSTER_NAME" ]; do
  echo "Cluster name is required."
  read -p "Enter EKS cluster name: " CLUSTER_NAME
done

echo
echo "Step 2: image"
read -p "Enter image URI (full path with registry and tag): " IMAGE_URI
while [ -z "$IMAGE_URI" ]; do
  echo "Image URI is required."
  read -p "Enter image URI (full path with registry and tag): " IMAGE_URI
done

echo
echo "Step 3: environment variables"
read -p "Enter value for DATABASE_SERVER (or press Enter to skip): " DATABASE_SERVER
read -p "Enter value for DATABASE_NAME (or press Enter to skip): " DATABASE_NAME
read -p "Enter value for DATABASE_USERNAME (or press Enter to skip): " DATABASE_USERNAME

echo
read -s -p "Enter value for DATABASE_PASSWORD (hidden, or press Enter to skip): " DATABASE_PASSWORD
echo

echo
echo "Step 4: configure kubectl for the EKS cluster"
echo "  aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME"
if ! aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"; then
  echo "ERROR: Failed to configure kubectl for cluster $CLUSTER_NAME (region $AWS_REGION)."
  echo "Check the AWS region and cluster name, and that your AWS credentials are valid."
  exit 1
fi

echo
echo "Step 5: check kubectl connection"
if ! kubectl cluster-info; then
  echo "ERROR: Cannot reach the Kubernetes cluster."
  echo "Check the kubeconfig, IAM permissions and cluster status, then retry."
  exit 1
fi

echo
echo "Step 6: render manifests"
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/namespace.yaml
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{DATABASE_SERVER}}|'"$DATABASE_SERVER"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{DATABASE_NAME}}|'"$DATABASE_NAME"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{DATABASE_USERNAME}}|'"$DATABASE_USERNAME"'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'"$NAMESPACE"'|g' kubernetes/deployment.yaml kubernetes/service.yaml kubernetes/ingress.yaml
rm -f kubernetes/namespace.yaml.bak kubernetes/deployment.yaml.bak kubernetes/service.yaml.bak kubernetes/ingress.yaml.bak

echo
echo "Step 7: apply namespace $NAMESPACE"
if ! kubectl apply -f kubernetes/namespace.yaml; then
  echo "ERROR: Failed to apply kubernetes/namespace.yaml."
  exit 1
fi

echo
echo "Step 8: create secret $SECRET_NAME in $NAMESPACE"
if ! kubectl create secret generic "$SECRET_NAME" -n "$NAMESPACE" \
  --from-literal=DATABASE_PASSWORD="$DATABASE_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -; then
  echo "ERROR: Failed to create secret $SECRET_NAME in $NAMESPACE."
  exit 1
fi

echo
echo "Step 9: apply deployment, service and ingress"
if ! kubectl apply -f kubernetes/deployment.yaml; then
  echo "ERROR: Failed to apply kubernetes/deployment.yaml."
  exit 1
fi
if ! kubectl apply -f kubernetes/service.yaml; then
  echo "ERROR: Failed to apply kubernetes/service.yaml."
  exit 1
fi
if ! kubectl apply -f kubernetes/ingress.yaml; then
  echo "ERROR: Failed to apply kubernetes/ingress.yaml."
  exit 1
fi

echo
echo "Step 10: wait for rollout"
if ! kubectl rollout status "$DEPLOYMENT" -n "$NAMESPACE" --timeout=300s; then
  echo "ERROR: Rollout of $DEPLOYMENT failed."
  echo "Troubleshooting:"
  echo "  kubectl describe deployment $APP_NAME -n $NAMESPACE"
  echo "  kubectl get pods -n $NAMESPACE"
  echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
  echo "  kubectl describe pod <pod-name> -n $NAMESPACE"
  echo "Rollback instructions:"
  echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  exit 1
fi

echo
echo "Step 11: show status"
kubectl get pods,svc,ingress -n "$NAMESPACE" || true

INGRESS_HOST=$(kubectl get ingress "$INGRESS_NAME" -n "$NAMESPACE" -o jsonpath='{.spec.rules[0].host}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
  echo ""
  echo "Application URL: https://$INGRESS_HOST"
else
  echo ""
  echo "Application URL: (ingress host not published yet; check kubectl get ingress $INGRESS_NAME -n $NAMESPACE)"
fi

echo
echo "Deployment complete."
