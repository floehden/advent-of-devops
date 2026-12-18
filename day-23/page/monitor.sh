# Watch network traffic
docker run --rm --net=host \
  nicolaka/netshoot \
  tcpdump -i any port 3000

# Monitor connections
docker stats --format "table {{.Container}}\t{{.NetIO}}"

# Inspect specific container network
docker inspect backend-api | jq '.[0].NetworkSettings'
