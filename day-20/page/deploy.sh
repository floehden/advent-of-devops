# Deploy AWS Secrets Manager
cd terraform
terraform apply

# Install External Secrets Operator
helm install external-secrets \
  external-secrets/external-secrets \
  -n external-secrets-system \
  --create-namespace

# Create SecretStore
kubectl apply -f secret-store.yaml

# Create ExternalSecret
kubectl apply -f external-secret.yaml

# Verify secret synced
kubectl get secret database-credentials -n production -o yaml
