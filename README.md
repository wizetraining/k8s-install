# cluster-app

Cluster Kubernetes complet et outillé : 1 master + N workers, Cilium, Longhorn, MetalLB,
Headlamp, metrics-server. Sert aux Labs 04 à 15.

## Changer de version ou de taille

**Un seul fichier à modifier : [`settings.env`](settings.env).**

| Variable | Rôle |
| --- | --- |
| `KUBERNETES_VERSION` | `X.Y.Z` ; dépôt apt, clé de signature, paquets, image etcd et `etcdctl` en sont déduits |
| `CONTAINERD_VERSION` | binaire officiel containerd (vide = paquet Ubuntu) |
| `CILIUM_VERSION`, `LONGHORN_VERSION` | versions des charts, à choisir compatibles avec `KUBERNETES_VERSION` |
| `METALLB_VERSION`, `HEADLAMP_VERSION`, `METRICS_SERVER_VERSION`, `HELM_VERSION` | vide = dernière version publiée |
| `WORKER_COUNT`, `*_CPUS`, `*_MEMORY` | taille du cluster (toujours un seul master) |

Matrices de compatibilité :
[Cilium](https://docs.cilium.io/en/stable/network/kubernetes/compatibility/) ·
[Longhorn](https://longhorn.io/docs/latest/best-practices/) ·
[containerd](https://containerd.io/releases/#kubernetes-support)

## Installer

```bash
./install.sh          # vagrant up, puis kubectl / Helm / longhornctl sur le poste, puis Headlamp
```

| Machine Vagrant | Nom du nœud | IP |
| --- | --- | --- |
| `master` | `master-node` | `192.168.56.10` |
| `node01` ... `nodeNN` | `worker-node01` ... | `192.168.56.11` ... |

## Organisation

| Fichier | Rôle |
| --- | --- |
| `settings.env` | toutes les versions et la topologie |
| `Vagrantfile` | VM, réseau, disques ; ne pas modifier |
| `scripts/common.sh` | tous les nœuds : système, disque Longhorn, containerd, paquets Kubernetes |
| `scripts/master.sh` | `kubeadm init`, etcdctl, Helm, Cilium, metrics-server |
| `scripts/addons.sh` | Headlamp, Longhorn, MetalLB |
| `scripts/node.sh` | jonction des workers |
| `install.sh` / `access-dashboard.sh` | côté poste |
