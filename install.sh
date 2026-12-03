#!/bin/bash
#
# Installation du cluster-app depuis le poste (Linux) :
# VM Vagrant, puis kubectl, Helm et longhornctl sur le poste, aux versions de settings.env.

set -euo pipefail
cd "$(dirname "$0")"
source ./settings.env

case "$(uname -m)" in
  x86_64)        ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) echo "Architecture non supportée : $(uname -m)" >&2; exit 1 ;;
esac

add_line() { grep -qxF "$2" "$1" 2>/dev/null || echo "$2" >> "$1"; }

# =============================================================================
# 1. Virtualisation et VM
# =============================================================================
# Autoriser toutes les plages IP pour les réseaux privés VirtualBox
cat <<CONF | sudo tee /etc/vbox/networks.conf > /dev/null
* 0.0.0.0/0 ::/0
CONF

vagrant plugin list | grep -q vagrant-disksize || vagrant plugin install vagrant-disksize
vagrant up

# =============================================================================
# 2. Outils sur le poste
# =============================================================================
sudo apt update && sudo apt install -y curl bash-completion vim git

# kubectl, à la version du cluster
curl -fsSLO "https://dl.k8s.io/release/v${KUBERNETES_VERSION}/bin/linux/${ARCH}/kubectl"
chmod +x ./kubectl
sudo mv ./kubectl /usr/local/bin/kubectl
kubectl version --client

# Complétion et alias
add_line ~/.bashrc 'source <(kubectl completion bash)'
add_line ~/.bashrc 'alias k=kubectl'
add_line ~/.bashrc 'complete -o default -F __start_kubectl k'

# Helm
curl -fsSL -o get_helm.sh https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3
chmod 700 get_helm.sh
if [ -n "${HELM_VERSION}" ]; then DESIRED_VERSION="${HELM_VERSION}" ./get_helm.sh; else ./get_helm.sh; fi
rm -f get_helm.sh

# =============================================================================
# 3. Accès au cluster (kubeconfig produit par le master dans ./configs)
# =============================================================================
mkdir -p ~/.kube
cp ./configs/config ~/.kube/config
chmod 600 ~/.kube/config
kubectl get nodes -o wide

# =============================================================================
# 4. Vérification des prérequis de Longhorn
# =============================================================================
curl -fsSL -o longhornctl \
  "https://github.com/longhorn/cli/releases/download/v${LONGHORN_VERSION}/longhornctl-linux-${ARCH}"
chmod +x longhornctl
KUBECONFIG="$HOME/.kube/config" ./longhornctl check preflight

# =============================================================================
# 5. Accès au Dashboard Headlamp
# =============================================================================
./access-dashboard.sh
