# kind vs k3d on Darwin arm64, 2026-12-18

Docker: OrbStack, 10 CPUs, 23.5 GiB.
Both clusters: 1 control plane + 2 workers, NGINX Gateway Fabric, the hello app with 2 replicas.
Node images were pulled before timing. Memory and CPU after 60s idle, from docker stats.

| | kind v0.33.0 | k3d v5.9.0 |
|---|---|---|
| Kubernetes | v1.37.0 | v1.37.4-k3s1 |
| node image | 885 MiB | 252 MiB |
| create command returns | 17.0 s | 16.3 s |
| all nodes Ready | 29.4 s | 16.8 s |
| + Gateway API, NGF, Gateway Programmed | 66.3 s | 58.1 s |
| + app deployed (skaffold run) | 88.6 s | 62.4 s |
| Docker containers | 3 | 4 |
| pods in all namespaces | 17 | 12 |
| memory, all containers | 1239 MiB | 1063 MiB |
| CPU at idle (100 = 1 core) | 30 % | 24 % |
| `kubectl top` works (after the idle time) | no | yes |
| StorageClass | standard (rancher.io/local-path)  | local-path (rancher.io/local-path)  |
| delete | 2.2 s | 3.2 s |

System pods (everything outside dev, gateway, nginx-gateway):

- kind: kube-system/coredns kube-system/etcd kube-system/kindnet kube-system/kube-apiserver kube-system/kube-controller-manager kube-system/kube-proxy kube-system/kube-scheduler local-path-storage/local-path-provisioner
- k3d: kube-system/coredns kube-system/helm-install-gateway-api-crd kube-system/local-path-provisioner kube-system/metrics-server kube-system/svclb-dev-gateway-nginx-3b47f2d1
