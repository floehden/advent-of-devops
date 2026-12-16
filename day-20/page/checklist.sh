# 1. No secrets in code
git grep -i "password\|secret\|api.key" -- '*.js' '*.py' '*.go' | grep -v "process.env"
# Should be empty

# 2. Secrets stored securely
aws secretsmanager list-secrets
# Should list secrets

# 3. K8s secrets exist
kubectl get secrets -A
# Should show synced secrets

# 4. External Secrets syncing
kubectl get externalsecrets -A
# Should show "SecretSynced"

# 5. Audit logging enabled
aws secretsmanager describe-secret --secret-id prod/database/credentials
# Should show LastAccessedDate

# 6. Rotation configured
aws secretsmanager describe-secret --secret-id prod/database/credentials | jq '.RotationRules'
# Should show rotation schedule
