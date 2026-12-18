# Check container runs as non-root
docker inspect myapp | jq '.[0].Config.User'
# Should not be "root" or empty

# Verify read-only filesystem
docker exec myapp touch /test
# Should fail

# Check capabilities
docker exec myapp capsh --print
# Should show minimal capabilities

# Test security headers
curl -I https://example.com
# Should include X-Frame-Options, etc.
