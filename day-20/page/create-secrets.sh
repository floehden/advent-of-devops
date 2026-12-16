# Create secret from literal values
kubectl create secret generic database-credentials \
  --from-literal=username=dbadmin \
  --from-literal=password=SuperSecret123 \
  --namespace=production

# Create secret from file
echo -n 'myapikey' > ./api-key.txt
kubectl create secret generic api-credentials \
  --from-file=api-key=./api-key.txt \
  --namespace=production

# Create from YAML (base64 encoded)
cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: database-credentials
  namespace: production
type: Opaque
data:
  username: ZGJhZG1pbg==  # base64 encoded
  password: U3VwZXJTZWNyZXQxMjM=
EOF
