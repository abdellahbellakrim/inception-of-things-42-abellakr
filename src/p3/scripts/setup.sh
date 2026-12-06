#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFS="$SCRIPT_DIR/../confs"
CLUSTER="iot"
ARGOCD_VERSION="v3.6.4"

echo "==> Creating the k3d cluster"
if ! k3d cluster get "$CLUSTER" >/dev/null 2>&1; then
  k3d cluster create "$CLUSTER" -p "8888:8888@loadbalancer" --wait
fi

echo "==> Creating namespaces"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace dev    --dry-run=client -o yaml | kubectl apply -f -

echo "==> Installing Argo CD ${ARGOCD_VERSION}"
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
kubectl wait -n argocd --for=condition=available deployment --all --timeout=300s
kubectl rollout status -n argocd statefulset/argocd-application-controller --timeout=300s

echo "==> Creating the Argo CD Application"
kubectl apply -f "$CONFS/application.yaml"

echo
echo "Argo CD admin password:"
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
echo
echo "UI:  kubectl port-forward svc/argocd-server -n argocd 8080:443  ->  https://localhost:8080"
echo "App: curl localhost:8888   (give it a minute to sync)"
