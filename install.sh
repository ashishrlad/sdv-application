#!/bin/bash
cd "$(dirname "$0")"

# Exit on any error
set -e

# Logging setup
LOG_FILE="install-$(date +%Y%m%d-%H%M%S).log"
exec &> >(tee -a "$LOG_FILE")

# --- User Input --
# Prompt for Master Node IPs
read -p "Enter the IP addresses of the master nodes, separated by spaces: " -a MASTER_IPS

# Prompt for Worker Node IPs
read -p "Enter the IP addresses of the worker nodes, separated by spaces: " -a WORKER_IPS

# Prompt for Virtual IP
read -p "Enter the Virtual IP (VIP) for the control plane: " VIRTUAL_IP

# Prompt for Kubernetes Version with default
read -p "Enter the Kubernetes version (e.g., 1.32.0, default: 1.32.0): " K8S_VERSION
if [ -z "$K8S_VERSION" ]; then
    K8S_VERSION="1.32.0"
fi

echo "--- Starting HA Kubernetes Cluster Installation ---"
echo "Master Nodes: ${MASTER_IPS[@]}"
echo "Worker Nodes: ${WORKER_IPS[@]}"
echo "Virtual IP: $VIRTUAL_IP"
echo "Kubernetes Version: $K8S_VERSION"
echo "-------------------------------------------------"

# --- Phase 1: Prerequisites and HAProxy Setup ---
ALL_NODES=("${MASTER_IPS[@]}" "${WORKER_IPS[@]}")
FIRST_MASTER=${MASTER_IPS[0]}

echo "--- Running Prerequisites on all nodes ---"
for node_ip in "${ALL_NODES[@]}"; do
    echo "Setting up prerequisites on node: $node_ip"
    scp ./scripts/k8s-prereqs.sh $node_ip:/tmp/
    ssh $node_ip "/tmp/k8s-prereqs.sh --k8s-version $K8S_VERSION"
done

echo "--- Configuring HAProxy on all master nodes ---"
for master_ip in "${MASTER_IPS[@]}"; do
    echo "Configuring HAProxy on master: $master_ip"
    scp ./scripts/haproxy.sh $master_ip:/tmp/
    ssh $master_ip "/tmp/haproxy.sh --virtual-ip $VIRTUAL_IP --master-ips \"${MASTER_IPS[@]}\""
done

# --- Phase 2: Initialize Kubernetes Control Plane ---
echo "--- Initializing Kubernetes on the first master: $FIRST_MASTER ---"
ssh $FIRST_MASTER "sudo kubeadm init --control-plane-endpoint \"$VIRTUAL_IP:6443\" --upload-certs --pod-network-cidr=10.195.0.0/16 --kubernetes-version=$K8S_VERSION"

# --- Configure kubectl for local and remote masters ---
echo "--- Configuring kubectl access ---"
mkdir -p $HOME/.kube
ssh $FIRST_MASTER "sudo cat /etc/kubernetes/admin.conf" > $HOME/.kube/config
chown $USER:$USER $HOME/.kube/config

# Copy kubeconfig to other masters
for i in $(seq 1 $((${#MASTER_IPS[@]} - 1))); do
    master_ip=${MASTER_IPS[$i]}
    echo "Copying kubeconfig to master: $master_ip"
    ssh $master_ip "mkdir -p /home/$USER/.kube"
    scp $HOME/.kube/config $master_ip:/home/$USER/.kube/config
    ssh $master_ip "sudo mkdir -p /root/.kube && sudo cp /home/$USER/.kube/config /root/.kube/config"
done

# --- Join Additional Masters and Workers ---
echo "--- Joining additional nodes to the cluster ---"
JOIN_COMMAND_FULL=$(ssh $FIRST_MASTER "kubeadm token create --print-join-command")
CERT_HASH=$(ssh $FIRST_MASTER "openssl x509 -pubkey -in /etc/kubernetes/pki/ca.crt | openssl rsa -pubin -outform der 2>/dev/null | openssl dgst -sha256 -hex | sed 's/^.* //'")
CONTROL_PLANE_JOIN_COMMAND="sudo $JOIN_COMMAND_FULL --control-plane --certificate-key $CERT_HASH"
WORKER_JOIN_COMMAND="sudo $JOIN_COMMAND_FULL"

# Join other masters
for i in $(seq 1 $((${#MASTER_IPS[@]} - 1))); do
    master_ip=${MASTER_IPS[$i]}
    echo "Joining master node $master_ip to the control plane..."
    ssh $master_ip "$CONTROL_PLANE_JOIN_COMMAND"
done

# Join worker nodes
for worker_ip in "${WORKER_IPS[@]}"; do
    echo "Joining worker node $worker_ip to the cluster..."
    ssh $worker_ip "$WORKER_JOIN_COMMAND"
done

echo "--- Phase 3: Deploy CNI and Core Services ---"
echo "Installing Calico CNI..."
kubectl apply -f https://raw.githubusercontent.com/projectcalico/calico/v3.28.0/manifests/calico.yaml

# The rest of the services will be deployed after the next phases are approved
./scripts/openebs.sh
./scripts/minio.sh --ip $VIRTUAL_IP
./scripts/mysql.sh
./scripts/redis.sh
./scripts/sdv-apps.sh
./scripts/monitoring.sh --ip $VIRTUAL_IP

final_summary() {
    echo "--- Installation Summary ---"
    echo "Kubernetes cluster is running."
    echo "Nodes:"
    kubectl get nodes -o wide
    echo "---"
    echo "Phase 1 has completed successfully!"
    echo "Next steps are to proceed with Phase 2 to adjust the cluster configuration."
}

final_summary

echo "Installation complete!"