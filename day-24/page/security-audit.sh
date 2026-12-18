# 1. No root user
docker inspect myapp | jq '.[0].Config.User' | grep -v "root"
# Should pass

# 2. Security headers present
curl -I https://example.com | grep -E "X-Frame-Options|Content-Security-Policy"
# Should show headers

# 3. TLS 1.2+ only
nmap --script ssl-enum-ciphers -p 443 example.com
# Should show TLS 1.2/1.3 only

# 4. No vulnerabilities
trivy image --severity CRITICAL myapp:hardened
# Should show 0 critical

# 5. Network policy active
kubectl get networkpolicy -n production
# Should list policy

# 6. Secrets not in environment
kubectl exec -n production myapp-xxx -- env | grep -i "password\|secret"
# Should be empty or from proper secrets
