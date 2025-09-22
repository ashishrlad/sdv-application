#!/bin/bash

# Exit on any error
set -e

# Logging setup
LOG_FILE="cleanup-$(date +%Y%m%d-%H%M%S).log"
exec &> >(tee -a "$LOG_FILE")

echo "--- Starting HA Kubernetes Cluster Cleanup ---"

# --- User Input ---
read -p "Enter the IP addresses of the master nodes, separated by spaces: " -a MASTER_IPS
read -p "Enter the IP addresses of the worker nodes, separated by spaces: " -a WORKER_IPS

ALL_NODES=("${MASTER_IPS[@]}" "${WORKER_IPS[@]}")

# --- Reset all nodes ---
echo "--- Resetting kubeadm on all nodes ---"
for node_ip in "${ALL_NODES[@]}"; do
    echo "Resetting node: $node_ip"
    ssh $node_ip "sudo kubeadm reset -f"
done

# --- Cleanup master nodes ---
echo "--- Cleaning up master nodes ---"
for master_ip in "${MASTER_IPS[@]}"; do
    echo "Cleaning up master node: $master_ip"
    ssh $master_ip "sudo apt-get purge -y haproxy && sudo rm -rf /etc/haproxy"
done

# --- Local Cleanup ---
echo "--- Performing local cleanup on this machine ---"
# Stop and disable kubelet
echo "Stopping and disabling kubelet..."
sudo systemctl stop kubelet || echo "kubelet not found, skipping..."
sudo systemctl disable kubelet || echo "kubelet not found, skipping..."

# Remove kubernetes packages
echo "Removing Kubernetes packages..."
sudo apt-mark unhold kubeadm kubectl kubelet || echo "Kubernetes packages not on hold."
sudo apt-get purge -y kubeadm kubectl kubelet || echo "Kubernetes packages not found, skipping..."
sudo apt-get autoremove -y

# Remove directories
echo "Removing directories..."
sudo rm -rf /etc/kubernetes
sudo rm -rf $HOME/.kube
sudo rm -rf /var/lib/etcd
sudo rm -rf /etc/containerd
sudo rm -rf /etc/cni
sudo rm -rf sdv-application

# Flush iptables
echo "Flushing iptables..."
sudo iptables -F && sudo iptables -t nat -F && sudo iptables -t mangle -F && sudo iptables -X

# Reload systemd
echo "Reloading systemd..."
sudo systemctl daemon-reload

# Find and remove any remaining kubelet binaries
echo "Searching for and removing any remaining kubelet binaries..."
sudo find / -name "kubelet" -type f -delete

echo "Cleanup complete."
echo "Note: /data/mysql-db-data/ and /data/minio-storage/ have not been removed on the respective nodes."