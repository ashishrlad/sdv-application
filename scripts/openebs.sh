#!/bin/bash

# Exit on any error
set -e

echo "--- Installing OpenEBS for Replicated Storage ---"

# 1. Create OpenEBS namespace
echo "Creating openebs namespace..."
kubectl create namespace openebs || echo "Namespace openebs already exists."

# 2. Add OpenEBS Helm repository
echo "Adding OpenEBS Helm repository..."
helm repo add openebs https://openebs.github.io/charts
helm repo update

# 3. Install OpenEBS
echo "Installing OpenEBS Helm chart..."
helm install openebs --namespace openebs openebs/openebs

echo "--- OpenEBS Installation Finished ---"
echo "Waiting for OpenEBS pods to be ready..."
kubectl wait --for=condition=Ready pod --all -n openebs --timeout=300s

echo "OpenEBS is ready."
