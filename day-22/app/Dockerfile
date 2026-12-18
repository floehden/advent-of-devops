# Two targets from one Dockerfile:
#   prod (default)  read-only sources owned by root, plain node
#   dev             sources owned by the node user, node --watch: Skaffold and Tilt copy changed
#                   files into the running container and node restarts in under a second.
ARG NODE_IMAGE=node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f

FROM ${NODE_IMAGE} AS base
ENV NODE_ENV=production
WORKDIR /app
EXPOSE 8080

FROM base AS dev
COPY --chown=node:node package.json ./
COPY --chown=node:node src ./src
USER node
CMD ["node", "--watch", "src/server.js"]

FROM base AS prod
COPY package.json ./
COPY src ./src
USER node
CMD ["node", "src/server.js"]
