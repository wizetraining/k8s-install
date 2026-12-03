#!/bin/bash
#
# Worker : jonction au cluster avec la commande générée par le master.

set -euxo pipefail
CONFIG_PATH="/vagrant/configs"

kubeadm reset -f
systemctl daemon-reload
systemctl restart kubelet

bash "$CONFIG_PATH/join.sh"

sudo -i -u vagrant bash <<SHELL
mkdir -p /home/vagrant/.kube
sudo cp -f ${CONFIG_PATH}/config /home/vagrant/.kube/config
sudo chown 1000:1000 /home/vagrant/.kube/config
kubectl label node $(hostname -s) node-role.kubernetes.io/worker=worker --overwrite
SHELL
