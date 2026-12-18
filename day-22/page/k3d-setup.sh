# Install k3d (macOS/Linux)
curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash

# Create cluster
# k3s ships Traefik, which would also claim port 80. Turn it off so the
# Gateway's proxy gets port 80 behind k3d's load balancer.
k3d cluster create dev \
  --agents 2 \
  --port "8080:80@loadbalancer" \
  --port "8443:443@loadbalancer" \
  --api-port 6443 \
  --k3s-arg "--disable=traefik@server:*"

# Verify
kubectl cluster-info

# List clusters
k3d cluster list
