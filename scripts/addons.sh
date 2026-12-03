#!/bin/bash
#
# Composants complémentaires : Headlamp, Longhorn, MetalLB.
# Versions et paramètres : /vagrant/settings.env.

set -euxo pipefail
source /vagrant/settings.env

chart_version() { [ -n "$1" ] && echo "--version $1" || true; }

helm repo add headlamp https://kubernetes-sigs.github.io/headlamp/
helm repo add longhorn https://charts.longhorn.io
helm repo add metallb https://metallb.github.io/metallb
helm repo update

### Headlamp (interface web) -------------------------------------------------------
# Release et ServiceAccount "my-headlamp" dans kube-system : utilisés par access-dashboard.sh.
helm upgrade --install my-headlamp headlamp/headlamp \
  --namespace kube-system $(chart_version "${HEADLAMP_VERSION}")

### Longhorn (stockage, CSI) -------------------------------------------------------
helm upgrade --install longhorn longhorn/longhorn \
  --namespace longhorn-system --create-namespace \
  --version "${LONGHORN_VERSION}"

### MetalLB (Services LoadBalancer) ------------------------------------------------
helm upgrade --install metallb metallb/metallb \
  --namespace metallb-system --create-namespace $(chart_version "${METALLB_VERSION}") \
  --set "controller.tolerations[0].key=node-role.kubernetes.io/control-plane" \
  --set "controller.tolerations[0].operator=Exists" \
  --set "controller.tolerations[0].effect=NoSchedule" \
  --set "speaker.tolerations[0].key=node-role.kubernetes.io/control-plane" \
  --set "speaker.tolerations[0].operator=Exists" \
  --set "speaker.tolerations[0].effect=NoSchedule"
kubectl rollout status deployment -n metallb-system metallb-controller --timeout=5m

# Le webhook de MetalLB peut mettre quelques secondes à répondre après le démarrage du contrôleur.
for attempt in $(seq 1 30); do
  kubectl apply -f - <<YAML && break
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: vagrant-pool
  namespace: metallb-system
spec:
  addresses:
  - ${METALLB_RANGE}
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: vagrant-adv
  namespace: metallb-system
spec:
  ipAddressPools:
  - vagrant-pool
YAML
  echo "Webhook MetalLB pas encore prêt (essai ${attempt}/30)..."; sleep 10
done
