#!/bin/bash
#
# Plan de contrôle : kubeadm init, etcdctl, Helm, Cilium, metrics-server.
# Versions et paramètres : /vagrant/settings.env. Adresse du nœud : NODE_IP (Vagrantfile).

set -euxo pipefail
source /vagrant/settings.env
: "${NODE_IP:?NODE_IP doit être fourni par le Vagrantfile}"

ARCH="$(dpkg --print-architecture)"
NODENAME="$(hostname -s)"
CONFIG_PATH="/vagrant/configs"

# Ajoute "--version X" à une commande helm si une version est renseignée.
chart_version() { [ -n "$1" ] && echo "--version $1" || true; }

### kubeadm init --------------------------------------------------------------
kubeadm config images pull --kubernetes-version "v${KUBERNETES_VERSION}"
kubeadm init \
  --kubernetes-version "v${KUBERNETES_VERSION}" \
  --apiserver-advertise-address="${NODE_IP}" \
  --apiserver-cert-extra-sans="${NODE_IP}" \
  --pod-network-cidr="${POD_CIDR}" \
  --service-cidr="${SERVICE_CIDR}" \
  --node-name "${NODENAME}" \
  --ignore-preflight-errors Swap

mkdir -p "$HOME/.kube"
cp -f /etc/kubernetes/admin.conf "$HOME/.kube/config"

### etcdctl / etcdutl, à la version d'etcd livrée avec ce Kubernetes --------------
ETCD_VERSION="$(kubeadm config images list --kubernetes-version "v${KUBERNETES_VERSION}" \
  | grep '/etcd:' | sed 's/.*://; s/-[0-9]*$//')"
ETCD_DIR="etcd-v${ETCD_VERSION}-linux-${ARCH}"
curl -fsSL -o /tmp/etcd.tgz "https://github.com/etcd-io/etcd/releases/download/v${ETCD_VERSION}/${ETCD_DIR}.tar.gz"
tar -xzf /tmp/etcd.tgz -C /tmp
install -m 0755 "/tmp/${ETCD_DIR}/etcdctl" "/tmp/${ETCD_DIR}/etcdutl" /usr/local/bin/
rm -f /tmp/etcd.tgz
rm -rf "/tmp/${ETCD_DIR:?}"
etcdctl version

### Partage du kubeconfig et de la commande de jonction (dossier /vagrant) -------
mkdir -p "$CONFIG_PATH"
rm -f "${CONFIG_PATH:?}"/*
cp /etc/kubernetes/admin.conf "$CONFIG_PATH/config"
kubeadm token create --print-join-command > "$CONFIG_PATH/join.sh"
chmod +x "$CONFIG_PATH/join.sh"

sudo -i -u vagrant bash <<SHELL
mkdir -p /home/vagrant/.kube
sudo cp -f ${CONFIG_PATH}/config /home/vagrant/.kube/config
sudo chown 1000:1000 /home/vagrant/.kube/config
SHELL

### Helm ----------------------------------------------------------------------
curl -fsSL -o /tmp/get_helm.sh https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3
chmod 700 /tmp/get_helm.sh
if [ -n "${HELM_VERSION}" ]; then DESIRED_VERSION="${HELM_VERSION}" /tmp/get_helm.sh; else /tmp/get_helm.sh; fi
rm -f /tmp/get_helm.sh

### Cilium (CNI) --------------------------------------------------------------
# ipam.mode=kubernetes : Cilium utilise les plages de Pods attribuées par Kubernetes (POD_CIDR).
helm repo add cilium https://helm.cilium.io/
helm repo update
helm upgrade --install cilium cilium/cilium --version "${CILIUM_VERSION}" \
  --namespace kube-system \
  --set ipam.mode=kubernetes
kubectl -n kube-system rollout status daemonset/cilium --timeout=15m
kubectl -n kube-system delete pods -l k8s-app=kube-dns --force --grace-period 0

### metrics-server (kubectl top, HPA) -------------------------------------------
# --kubelet-insecure-tls : les certificats des kubelets kubeadm sont auto-signés.
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/
helm repo update
helm upgrade --install metrics-server metrics-server/metrics-server \
  --namespace kube-system $(chart_version "${METRICS_SERVER_VERSION}") \
  --set 'args={--kubelet-insecure-tls}'
