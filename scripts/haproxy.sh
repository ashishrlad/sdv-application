#!/bin/bash

# Exit on any error
set -e

# --- Script to Install and Configure HAProxy for K8s Control Plane ---

# Usage: ./haproxy.sh --virtual-ip <VIP> --master-ips "ip1 ip2 ip3"

# --- Parse Command-Line Arguments ---
while [[ "$#" -gt 0 ]]; do
    case $1 in
        --virtual-ip) VIRTUAL_IP="$2"; shift ;;
        --master-ips) MASTER_IPS=($2); shift ;;
        *) echo "Unknown parameter passed: $1"; exit 1 ;;
    esac
    shift
done

if [ -z "$VIRTUAL_IP" ] || [ ${#MASTER_IPS[@]} -eq 0 ]; then
    echo "Usage: $0 --virtual-ip <VIP> --master-ips \"ip1 ip2 ip3\""
    exit 1
fi

echo "--- Installing and Configuring HAProxy ---"
echo "Virtual IP: $VIRTUAL_IP"
echo "Master Nodes: ${MASTER_IPS[@]}"

# 1. Install HAProxy
if ! command -v haproxy &> /dev/null; then
    sudo apt-get update
    sudo apt-get install -y haproxy
else
    echo "HAProxy is already installed."
fi

# 2. Configure HAProxy for K8s API Server
echo "Configuring HAProxy for Kubernetes control plane..."

# Create the HAProxy configuration file
sudo tee /etc/haproxy/haproxy.cfg > /dev/null <<EOF
frontend kubernetes-frontend
    bind $VIRTUAL_IP:6443
    mode tcp
    option tcplog
    default_backend kubernetes-backend

backend kubernetes-backend
    mode tcp
    balance roundrobin
    option tcp-check
EOF

# Add each master node to the backend configuration
for i in "${!MASTER_IPS[@]}"; do
    sudo tee -a /etc/haproxy/haproxy.cfg > /dev/null <<EOF
    server master-$i ${MASTER_IPS[$i]}:6443 check fall 3 rise 2
EOF
done

# 3. Allow HAProxy to bind to the VIP
# This is necessary to allow a process to bind to an IP that it doesn't own
if ! sysctl net.ipv4.ip_nonlocal_bind | grep -q "1"; then
    echo "net.ipv4.ip_nonlocal_bind = 1" | sudo tee -a /etc/sysctl.conf
    sudo sysctl -p
fi

# 4. Restart HAProxy to apply changes
echo "Restarting HAProxy..."
sudo systemctl enable haproxy
sudo systemctl restart haproxy

echo "--- HAProxy Setup Finished ---"
