# Build hardened image
docker build -t myapp:hardened -f Dockerfile.hardened .

# Run with security options
docker run -d \
  --name myapp \
  --read-only \
  --tmpfs /tmp \
  --tmpfs /app/logs \
  --security-opt=no-new-privileges:true \
  --cap-drop=ALL \
  --cap-add=NET_BIND_SERVICE \
  -p 3000:3000 \
  myapp:hardened

# Deploy hardened Kubernetes config
kubectl apply -f hardened-deployment.yaml

# Run security checks
./security-checklist.sh
