# 1. All containers running
docker compose ps
# All should be "Up (healthy)"

# 2. Networks created
docker network ls | grep -E "frontend-net|backend-net|database-net"
# Should show 3 networks

# 3. Containers on correct networks
docker network inspect backend-net | jq '.[0].Containers'
# Should list expected containers

# 4. DNS resolution works
docker compose exec frontend nslookup backend-api
# Should resolve

# 5. Port mapping correct
docker compose port frontend 80
# Should show host port mapping

# 6. Inter-container communication works
docker compose exec frontend wget -q -O- http://backend-api:3000/health
# Should succeed
