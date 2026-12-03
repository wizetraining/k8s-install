# -*- mode: ruby -*-
# vi: set ft=ruby :
#
# cluster-app : 1 master + N workers, Kubernetes complet et outillé
# (Cilium, Longhorn, MetalLB, Headlamp, metrics-server).
#
# Toute la configuration se trouve dans settings.env : ce fichier n'a pas à être modifié.

require "fileutils"

# Lecture de settings.env (format CLE="valeur", commentaires #).
def load_settings(path)
  File.readlines(path).each_with_object({}) do |line, settings|
    line = line.strip
    next if line.empty? || line.start_with?("#")
    key, value = line.split("=", 2)
    next if value.nil?
    value = value.sub(/\s+#.*\z/, "").strip
    value = value[1..-2] if value.length >= 2 && value.start_with?('"') && value.end_with?('"')
    settings[key.strip] = value
  end
end

S            = load_settings(File.join(__dir__, "settings.env"))
WORKER_COUNT = Integer(S.fetch("WORKER_COUNT"))
MASTER_IP    = "#{S.fetch('NETWORK_PREFIX')}.#{S.fetch('MASTER_IP_SUFFIX')}"

def worker_ip(i)
  "#{S.fetch('NETWORK_PREFIX')}.#{Integer(S.fetch('MASTER_IP_SUFFIX')) + i}"
end

def worker_vm_name(i)          # vagrant ssh node01
  format("node%02d", i)
end

def worker_hostname(i)         # nom du nœud Kubernetes
  format("worker-node%02d", i)
end

# /etc/hosts identique sur toutes les VM (bloc régénéré à chaque provisionnement).
HOSTS = ["#{MASTER_IP} master-node"] + (1..WORKER_COUNT).map { |i| "#{worker_ip(i)} #{worker_hostname(i)}" }
HOSTS_SCRIPT = <<~SHELL
  sed -i '/# cluster-app$/d' /etc/hosts
  #{HOSTS.map { |h| "echo '#{h} # cluster-app' >> /etc/hosts" }.join("\n  ")}
SHELL

# Ressources VirtualBox + disque supplémentaire dédié à Longhorn.
def configure_vbox(vb, machine, cpus, memory)
  vb.cpus   = cpus
  vb.memory = memory
  vb.customize ["modifyvm", :id, "--groups", "/#{S.fetch('CLUSTER_NAME')}"]

  disk_path = File.join(__dir__, ".vagrant", "machines", machine, "virtualbox", "extra_disk.vdi")
  unless File.exist?(disk_path)
    FileUtils.mkdir_p(File.dirname(disk_path))
    vb.customize ["createhd", "--filename", disk_path, "--size", Integer(S.fetch("LONGHORN_DISK_SIZE_MB"))]
  end
  vb.customize ["storageattach", :id, "--storagectl", "SATA Controller", "--port", 1, "--device", 0,
                "--type", "hdd", "--medium", disk_path]
end

Vagrant.configure("2") do |config|
  arm = %w[aarch64 arm64].include?(`uname -m`.strip)
  config.vm.box = "#{S.fetch('BOX')}#{arm ? '-arm64' : ''}"

  if Vagrant.has_plugin?("vagrant-disksize")
    config.disksize.size = S.fetch("ROOT_DISK_SIZE")
  end

  config.vm.provision "hosts", type: "shell", inline: HOSTS_SCRIPT

  # --- Master -----------------------------------------------------------------
  config.vm.define "master" do |master|
    master.vm.hostname = "master-node"
    master.vm.network "private_network", ip: MASTER_IP
    master.vm.provider "virtualbox" do |vb|
      configure_vbox(vb, "master", Integer(S.fetch("MASTER_CPUS")), Integer(S.fetch("MASTER_MEMORY")))
    end
    master.vm.provision "common", type: "shell", path: "scripts/common.sh", env: { "NODE_IP" => MASTER_IP }
    master.vm.provision "master", type: "shell", path: "scripts/master.sh", env: { "NODE_IP" => MASTER_IP }
    master.vm.provision "addons", type: "shell", path: "scripts/addons.sh"
  end

  # --- Workers ----------------------------------------------------------------
  (1..WORKER_COUNT).each do |i|
    config.vm.define worker_vm_name(i) do |node|
      node.vm.hostname = worker_hostname(i)
      node.vm.network "private_network", ip: worker_ip(i)
      node.vm.provider "virtualbox" do |vb|
        configure_vbox(vb, worker_vm_name(i), Integer(S.fetch("WORKER_CPUS")), Integer(S.fetch("WORKER_MEMORY")))
      end
      node.vm.provision "common", type: "shell", path: "scripts/common.sh", env: { "NODE_IP" => worker_ip(i) }
      node.vm.provision "node",   type: "shell", path: "scripts/node.sh"
    end
  end
end
