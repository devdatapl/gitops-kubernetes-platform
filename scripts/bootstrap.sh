#!/usr/bin/env bash
# Local bootstrap: kind cluster -> Argo CD -> root application.
# After this, every change happens through Git.
#
# Requirements: docker, kind, kubectl, helm
set -euo pipefail

CLUSTER="platform"
ARGOCD_CHART_VERSION="10.19.1"  # Argo CD v3.6
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

for bin in docker kind kubectl helm; do
  command -v "$bin" >/dev/null || { echo "missing: $bin" >&2; exit 1; }
done

if ! kind get clusters | grep -qx "$CLUSTER"; then
  kind create cluster --config "$ROOT/cluster/kind-config.yaml"
fi

helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm upgrade --install argocd argo/argo-cd \
  --namespace argocd --create-namespace \
  --version "$ARGOCD_CHART_VERSION" \
  --set configs.params."server\.insecure"=true \
  --wait

kubectl apply -f "$ROOT/bootstrap/root-app.yaml"

echo
echo "Argo CD admin password:"
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
echo
echo "UI:  kubectl -n argocd port-forward svc/argocd-server 8443:80  ->  http://localhost:8443"
echo "App (after sync):"
echo "  svc=\$(kubectl -n envoy-gateway-system get svc -l gateway.envoyproxy.io/owning-gateway-name=platform-gateway -o name)"
echo "  kubectl -n envoy-gateway-system port-forward \"\$svc\" 8080:80"
echo "  curl -H 'Host: shop-dev.localtest.me' http://localhost:8080/version"
