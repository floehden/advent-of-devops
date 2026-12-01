# Node.js variant (bonus): single stage, the Node runtime has to ship with the app.
# Build: docker build -t advent-day1:node bonus/node
FROM node:24-alpine

WORKDIR /app
COPY app.js .

# The official image already has an unprivileged `node` user (UID 1000)
USER node
EXPOSE 8000

ENTRYPOINT ["node", "app.js"]
