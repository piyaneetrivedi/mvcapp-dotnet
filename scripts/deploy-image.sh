#!/bin/bash
# Deploy the pushed image to AWS EKS.
# Run from the repository root; the script does not change directory.
set -e
set -o pipefail

NAME="contosouniversity"

rollback_hint() {
  echo "Rollback: kubectl rollout undo deployment/$NAME -n $NAME"
  exit 1
}

echo "============================================"
echo " Deploy image to AWS EKS"
echo "============================================"

# 1. Prompts: cluster details, image URI and environment variables.
read -p "AWS region: " AWS_REGION
read -p "EKS cluster name: " CLUSTER_NAME
read -p "Image URI (full path with registry and tag): " IMAGE_URI
read -p "Enter value for Urls__TutorialUrl (or press Enter to skip): " TUTORIAL_URL
read -p "Enter value for Urls__DownloadUrl (or press Enter to skip): " DOWNLOAD_URL
read -s -p "Enter value for ConnectionStrings__SchoolDB (credential): " CONNECTION_STRING
echo

if [ -z "$CONNECTION_STRING" ]; then
  echo "Error: ConnectionStrings__SchoolDB is required"
  rollback_hint
fi

# 2. Configure kubectl for the EKS cluster.
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" || {
  echo "Error: failed to configure kubectl for the EKS cluster"
  rollback_hint
}

kubectl cluster-info || {
  echo "Error: kubectl cannot reach the EKS cluster"
  rollback_hint
}

# 3. Apply the namespace, then create the Secret before the Deployment.
kubectl apply -f kubernetes/namespace.yaml || {
  echo "Error: failed to apply namespace.yaml"
  rollback_hint
}

kubectl create secret generic "$NAME-secrets" -n "$NAME" \
  --from-literal="ConnectionStrings__SchoolDB=$CONNECTION_STRING" \
  --dry-run=client -o yaml | kubectl apply -f - || {
    echo "Error: failed to create the $NAME-secrets Secret"
    rollback_hint
}

# 4. Fill in the placeholders in deployment.yaml (sed -i.bak, pipe delimiter).
sed -i.bak 's|{{IMAGE_URI}}|'"$IMAGE_URI"'|g' kubernetes/deployment.yaml || {
  echo "Error: failed to fill {{IMAGE_URI}} into deployment.yaml"
  rollback_hint
}
rm -f kubernetes/deployment.yaml.bak

if [ -n "$TUTORIAL_URL" ]; then
  sed -i.bak 's|{{Urls__TutorialUrl}}|'"$TUTORIAL_URL"'|g' kubernetes/deployment.yaml || {
    echo "Error: failed to fill {{Urls__TutorialUrl}} into deployment.yaml"
    rollback_hint
  }
  rm -f kubernetes/deployment.yaml.bak
else
  sed -i.bak '/Urls__TutorialUrl/d' kubernetes/deployment.yaml || {
    echo "Error: failed to remove the {{Urls__TutorialUrl}} entry"
    rollback_hint
  }
  rm -f kubernetes/deployment.yaml.bak
fi

if [ -n "$DOWNLOAD_URL" ]; then
  sed -i.bak 's|{{Urls__DownloadUrl}}|'"$DOWNLOAD_URL"'|g' kubernetes/deployment.yaml || {
    echo "Error: failed to fill {{Urls__DownloadUrl}} into deployment.yaml"
    rollback_hint
  }
  rm -f kubernetes/deployment.yaml.bak
else
  sed -i.bak '/Urls__DownloadUrl/d' kubernetes/deployment.yaml || {
    echo "Error: failed to remove the {{Urls__DownloadUrl}} entry"
    rollback_hint
  }
  rm -f kubernetes/deployment.yaml.bak
fi

if grep -q '{{' kubernetes/deployment.yaml; then
  echo "Error: unresolved placeholders remain in deployment.yaml"
  rollback_hint
fi

# 5. Apply the remaining manifests in order.
kubectl apply -f kubernetes/deployment.yaml || {
  echo "Error: failed to apply deployment.yaml"
  rollback_hint
}
kubectl apply -f kubernetes/service.yaml || {
  echo "Error: failed to apply service.yaml"
  rollback_hint
}
kubectl apply -f kubernetes/ingress.yaml || {
  echo "Error: failed to apply ingress.yaml"
  rollback_hint
}

# 6. Wait for rollout, then show the pods and the application's URL.
kubectl rollout status deployment/$NAME -n $NAME || {
  echo "Error: rollout did not finish"
  rollback_hint
}

kubectl get pods,svc,ingress -n $NAME

APP_HOST="$(kubectl get ingress $NAME-ingress -n $NAME -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
if [ -n "$APP_HOST" ]; then
  echo "Application URL: http://$APP_HOST"
else
  echo "Application URL: the load balancer host is not available yet; check the ingress after it finishes provisioning"
fi

echo
echo "Deployed: $NAME"
echo "To roll back: kubectl rollout undo deployment/$NAME -n $NAME"
