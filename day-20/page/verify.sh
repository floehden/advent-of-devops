# Check AWS secret
aws secretsmanager get-secret-value \
  --secret-id prod/database/credentials \
  --query SecretString \
  --output text | jq .

# Check Kubernetes secret
kubectl get secret database-credentials -n production -o jsonpath='{.data.username}' | base64 -d
echo

# Verify ExternalSecret status
kubectl describe externalsecret database-credentials -n production
