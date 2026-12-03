#!/bin/bash
#
# Socle commun à tous les nœuds (master et workers) :
# système, disque Longhorn, containerd, paquets Kubernetes.
# Versions et paramètres : /vagrant/settings.env. Adresse du nœud : NODE_IP (Vagrantfile).

set -euxo pipefail
source /vagrant/settings.env
: "${NODE_IP:?NODE_IP doit être fourni par le Vagrantfile}"

K8S_MINOR="${KUBERNETES_VERSION%.*}"                                  # 1.37.1 -> 1.37
K8S_KEYRING="/etc/apt/keyrings/kubernetes-${K8S_MINOR//./-}-apt-keyring.gpg"
ARCH="$(dpkg --print-architecture)"                                   # amd64 | arm64
export DEBIAN_FRONTEND=noninteractive

# Ajoute une ligne à un fichier si elle n'y est pas déjà (provisionnement rejouable).
add_line() { grep -qxF "$2" "$1" 2>/dev/null || echo "$2" >> "$1"; }

### Vérifications -------------------------------------------------------------
source /etc/lsb-release
if [ "$DISTRIB_RELEASE" != "24.04" ]; then
  echo "Ce script est prévu pour Ubuntu 24.04 (détecté : ${DISTRIB_DESCRIPTION})." >&2
  exit 1
fi

### Disque dédié à Longhorn (LVM sur /dev/sdb, monté sur /var/lib/longhorn) --
apt-get update -y
apt-get install -y lvm2
DISK_DEV="/dev/sdb"; VG_NAME="longhorn-vg"; LV_NAME="longhorn-lv"; MOUNT_POINT="/var/lib/longhorn"
if [ -b "$DISK_DEV" ]; then
  pvs "$DISK_DEV" >/dev/null 2>&1          || pvcreate "$DISK_DEV"
  vgs "$VG_NAME" >/dev/null 2>&1           || vgcreate "$VG_NAME" "$DISK_DEV"
  lvs "$VG_NAME/$LV_NAME" >/dev/null 2>&1  || lvcreate -l 100%FREE -n "$LV_NAME" "$VG_NAME"
  LV_DEVICE="/dev/$VG_NAME/$LV_NAME"
  blkid "$LV_DEVICE" >/dev/null 2>&1       || mkfs.ext4 "$LV_DEVICE"
  mkdir -p "$MOUNT_POINT"
  mountpoint -q "$MOUNT_POINT"             || mount "$LV_DEVICE" "$MOUNT_POINT"
  UUID=$(blkid -s UUID -o value "$LV_DEVICE")
  add_line /etc/fstab "UUID=$UUID $MOUNT_POINT ext4 defaults 0 0"
else
  echo "ATTENTION : disque $DISK_DEV absent, Longhorn utilisera le disque système."
fi

### Terminal ------------------------------------------------------------------
apt-get install -y bash-completion binutils
for line in 'colorscheme ron' 'set tabstop=2' 'set shiftwidth=2' 'set expandtab'; do add_line ~/.vimrc "$line"; done
for line in 'source <(kubectl completion bash)' 'alias k=kubectl' 'alias c=clear' 'complete -o default -F __start_kubectl k'; do
  add_line ~/.bashrc "$line"
done

### Swap ----------------------------------------------------------------------
swapoff -a
sed -i '/\sswap\s/ s/^\([^#].*\)$/#\1/g' /etc/fstab

### Nettoyage (rend le provisionnement rejouable) -----------------------------
kubeadm reset -f || true
apt-mark unhold kubelet kubeadm kubectl kubernetes-cni containerd || true

### Paquets Kubernetes --------------------------------------------------------
apt-get install -y apt-transport-https ca-certificates curl gpg open-iscsi nfs-common cryptsetup dmsetup
mkdir -p /etc/apt/keyrings
curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${K8S_MINOR}/deb/Release.key" | gpg --dearmor --yes -o "$K8S_KEYRING"
echo "deb [signed-by=${K8S_KEYRING}] https://pkgs.k8s.io/core:/stable:/v${K8S_MINOR}/deb/ /" \
  > /etc/apt/sources.list.d/kubernetes.list
apt-get update -y
apt-get install -y --allow-downgrades --allow-change-held-packages containerd \
  "kubelet=${KUBERNETES_VERSION}-*" "kubeadm=${KUBERNETES_VERSION}-*" "kubectl=${KUBERNETES_VERSION}-*" kubernetes-cni
apt-mark hold kubelet kubeadm kubectl kubernetes-cni

### containerd ----------------------------------------------------------------
# Le paquet Ubuntu fournit l'unité systemd et runc ; on remplace ses binaires par la version choisie.
if [ -n "${CONTAINERD_VERSION}" ]; then
  curl -fsSL -o /tmp/containerd.tgz \
    "https://github.com/containerd/containerd/releases/download/v${CONTAINERD_VERSION}/containerd-${CONTAINERD_VERSION}-linux-${ARCH}.tar.gz"
  systemctl stop containerd || true
  tar -xzf /tmp/containerd.tgz -C /usr          # l'archive contient bin/ -> /usr/bin
  rm -f /tmp/containerd.tgz
  apt-mark hold containerd                      # un apt upgrade ne doit pas écraser ces binaires
  systemctl unmask containerd || true
fi

cat > /etc/modules-load.d/containerd.conf <<CONF
overlay
br_netfilter
CONF
for mod in overlay br_netfilter iscsi_tcp dm_crypt nfs; do modprobe "$mod"; done

cat > /etc/sysctl.d/99-kubernetes-cri.conf <<CONF
net.bridge.bridge-nf-call-iptables  = 1
net.ipv4.ip_forward                 = 1
net.bridge.bridge-nf-call-ip6tables = 1
CONF
sysctl --system

# Configuration adaptée à la version majeure réellement installée (pilote de cgroups systemd).
mkdir -p /etc/containerd
CONTAINERD_MAJOR="$(containerd --version | awk '{print $3}' | sed 's/^v//' | cut -d. -f1)"
if [ "$CONTAINERD_MAJOR" -ge 2 ]; then
  cat > /etc/containerd/config.toml <<CONF
version = 3
root = "/var/lib/containerd"
state = "/run/containerd"
oom_score = 0

[plugins."io.containerd.cri.v1.runtime".containerd.runtimes.runc]
  runtime_type = "io.containerd.runc.v2"

  [plugins."io.containerd.cri.v1.runtime".containerd.runtimes.runc.options]
    SystemdCgroup = true
CONF
else
  containerd config default > /etc/containerd/config.toml
  sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
fi

# crictl est fourni par le paquet cri-tools (dépendance de kubeadm), à la version mineure de Kubernetes.
echo "runtime-endpoint: unix:///run/containerd/containerd.sock" > /etc/crictl.yaml

### kubelet -------------------------------------------------------------------
# --node-ip : le kubelet annonce l'IP du réseau privé, et non celle de l'interface NAT de Vagrant.
cat > /etc/default/kubelet <<CONF
KUBELET_EXTRA_ARGS="--container-runtime-endpoint=unix:///run/containerd/containerd.sock --node-ip=${NODE_IP}"
CONF

### Démarrage des services ----------------------------------------------------
systemctl daemon-reload
systemctl enable containerd
systemctl restart containerd
systemctl enable kubelet
systemctl restart kubelet

containerd --version
kubeadm version -o short
ls -l /run/containerd/containerd.sock
