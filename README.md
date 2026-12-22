# gitops-kubernetes-platform

GitOps platform for Kubernetes with **Argo CD**: a hardened Helm chart for `shop-api`,
platform add-ons (Kyverno, Envoy Gateway), admission policies including
**image signature verification**, and an automated promotion flow from dev to prod.

Runs locally on a 3-node `kind` cluster; the same manifests target AKS from
[`azure-terraform-platform`](https://github.com/devdatapl/azure-terraform-platform).

![Output of the checks in gitops-kubernetes-platform](docs/images/demo.png)

*Manifests and policies are tested before Argo CD sees them. From the CI log, shortened.*

## How it fits together

```mermaid
flowchart LR
    CI["cloud-native-service-cicd<br/>build · scan · sign"] -- repository_dispatch<br/>digest --> PR1["PR: environments/dev<br/>auto-merge"]
    PR1 --> GIT[(Git: main)]
    DEV2[manual promote] --> PR2["PR: environments/prod<br/>CODEOWNERS review"] --> GIT
    GIT --> ARGO[Argo CD]
    ARGO --> K[Kubernetes]
    K -- admission --> KY{"Kyverno<br/>signature · PSS restricted<br/>resources · no :latest"}
```

Sync order (Argo CD sync waves): `AppProject` → Kyverno + Envoy Gateway → policies + shared
Gateway → workloads. Policies are in place before the first workload pod is admitted.

## Repository layout

```
bootstrap/root-app.yaml     the only manifest applied by hand (app-of-apps)
argocd/                     AppProject, add-on Applications, ApplicationSet for shop-api
charts/shop-api/            Helm chart
environments/<env>/         values per environment (the promotion target)
platform/gateway/           GatewayClass + shared Gateway (owned by the platform team)
policies/                   Kyverno CEL policies (ValidatingPolicy, ImageValidatingPolicy) + offline tests
cluster/kind-config.yaml    local 3-zone cluster
```

## Quick start (local)

```bash
./scripts/bootstrap.sh       # kind + Argo CD + root app; prints the admin password
kubectl -n argocd get applications
```

## Design decisions

**Argo CD (pull) instead of `kubectl apply` from CI (push).** The cluster pulls its desired state
from Git, so CI needs no cluster credentials at all, and a private AKS API server is not a
problem. Drift is corrected automatically (`selfHeal`). Flux would work equally well; Argo CD
was chosen for its UI, which helps when developers debug their own deployments.

**Promotion through Git, approval through pull requests.** Both environments auto-sync. What
protects prod is that `environments/prod/` can only change through a reviewed PR
(`CODEOWNERS`). This keeps one audit trail (Git history) instead of approvals spread across
CI and Argo CD. Images are referenced by **digest**, so what was tested in dev is byte-for-byte
what runs in prod.

**Gateway API instead of Ingress.** ingress-nginx was retired in March 2026, and Ingress
features depend on controller-specific annotations. `HTTPRoute` is a standard API; the shared
`Gateway` belongs to the platform team, while app teams attach routes only from allowed
namespaces. Envoy Gateway is the implementation here; Cilium or Istio could replace it without
changing the chart.

**Defence in depth for workload security.**
- Chart defaults: non-root, read-only root FS, all capabilities dropped, seccomp, no SA token.
- Namespace label: Pod Security Admission `restricted` (native, primary enforcement).
- Kyverno: the essential checks again, plus image signature verification. PSA cannot run outside
  a cluster, Kyverno CLI can, so CI checks rendered manifests against the same rules and a
  violation fails the PR rather than the sync.

**CEL-based Kyverno policies, not `ClusterPolicy`.** Kyverno 1.19 deprecated the legacy
`kyverno.io/v1 ClusterPolicy`, and 1.20 no longer executes it. The policies here use
`policies.kyverno.io/v1` `ValidatingPolicy` and `ImageValidatingPolicy` (CEL, aligned with the
Kubernetes-native ValidatingAdmissionPolicy). One detail found while testing: scoping by
`object.metadata.namespace` silently stops matching Deployments under autogen, because the
expression is rewritten to the pod template. The policies therefore scope by
`request.namespace`, and the tests include a Deployment to guard against this.

**Keyless signature verification.** Kyverno only admits images whose Sigstore certificate says
they were built by `ci.yml` on `main` of the service repository. A stolen registry token alone
is not enough to run a malicious image.

**No CPU limits, but memory limits.** CPU limits cause CFS throttling and latency spikes even on
idle nodes; requests already guarantee a fair share. A memory limit is kept because memory is
not compressible and a leak would otherwise affect the whole node.

**HPA owns replicas.** The Deployment omits `replicas` when autoscaling is enabled, and Argo CD
ignores `/spec/replicas`; otherwise self-heal and the HPA would keep overriding each other.

## Limitations

- dev and prod share one local cluster (separate namespaces). In a real setup they would be
  separate clusters; the ApplicationSet would switch to a cluster generator.
- Argo CD itself is installed by script, not managed by Argo CD.
- No secret management in this repo; that is the topic of
  [`workload-identity-zero-secrets`](https://github.com/devdatapl/workload-identity-zero-secrets).
- No progressive delivery yet (Argo Rollouts canary with metric analysis would be the next step).
