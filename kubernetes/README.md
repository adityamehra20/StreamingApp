# Plain Kubernetes manifests

These are the manifests behind Task 2 of the assignment guide: one Deployment and one ClusterIP
Service per component, a shared ConfigMap and Secret, the MongoDB StatefulSet with its
PersistentVolumeClaim, Redis for chat, and the Ingress.

They are **generated from the Helm chart** (`scripts/render-manifests.sh`), so they always match
`helm/streamingapp`. Edit the chart, not these files. The Helm chart is the supported way to
deploy; these files exist so the raw objects can be read and applied without Helm.

| Folder | Content |
| --- | --- |
| `namespace.yaml` | `streamingapp` namespace |
| `config/` | ConfigMap, ServiceAccount, `secret.example.yaml` (placeholder values only) |
| `deployments/` | auth, streaming, admin, chat, frontend (probes, resources, `maxUnavailable: 0`, `maxSurge: 1`) |
| `services/` | `auth-svc`, `streaming-svc`, `admin-svc`, `chat-svc`, `frontend-svc` (ClusterIP) |
| `mongo/` | StatefulSet with `volumeClaimTemplates` and the headless Service `mongo` |
| `redis/` | Redis Deployment and Service (Socket.IO adapter for multi-replica chat) |
| `ingress/` | One Ingress routing `/`, `/api/auth`, `/api/streaming`, `/api/admin`, `/api/chat`, `/socket.io` |
| `policies/` | PodDisruptionBudgets |

## Apply without Helm (local cluster)

```bash
# 1. Replace YOUR_DOCKERHUB_USER in kubernetes/deployments/*.yaml (or set DOCKERHUB_USER in
#    config/project.env and run scripts/render-manifests.sh again).
# 2. Copy the Secret example and put real values in the copy (do not commit it):
cp kubernetes/config/secret.example.yaml kubernetes/config/secret.yaml

kubectl apply -f kubernetes/namespace.yaml
kubectl apply -f kubernetes/config/configmap.yaml -f kubernetes/config/serviceaccount.yaml -f kubernetes/config/secret.yaml
kubectl apply -f kubernetes/mongo -f kubernetes/redis
kubectl apply -f kubernetes/deployments -f kubernetes/services -f kubernetes/policies
kubectl apply -f kubernetes/ingress
kubectl -n streamingapp get pods,svc,ingress
```

The Ingress uses the host `streamingapp.local` and the cluster's default IngressClass.
`kubernetes/config/secret.yaml` is ignored by git. EKS deployments use the Helm chart
(see [docs/deployment-guide.md](../docs/deployment-guide.md)).