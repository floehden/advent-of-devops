# Pinned to a minor version: node:24-alpine moves to new releases without notice
FROM node:24.23-alpine

# Small init process for PID 1 (see ENTRYPOINT below)
RUN apk add --no-cache tini

WORKDIR /app

# Dependency files first: npm needs package.json to know what to install.
# Copying them on their own keeps the install layer cached when only code changes.
COPY package.json package-lock.json ./

# Install exactly what the lock file says, without dev dependencies
RUN npm ci --omit=dev

# Application code last, since it changes most often
COPY server.js ./

# server.js reads PORT (default 3000); set it here so EXPOSE and HEALTHCHECK agree with the app
ENV PORT=3000
EXPOSE 3000

# Run as the unprivileged user that ships with the node image
USER node

# Docker checks /health regularly and shows (healthy) or (unhealthy) in `docker ps`.
# The image has no curl, so this uses BusyBox wget. During the start period it checks
# every 2 s, so the status is known quickly after startup.
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --start-interval=2s --retries=3 \
  CMD wget -q -O /dev/null "http://localhost:${PORT}/health" || exit 1

# PID 1 has no default SIGTERM handler, so node as PID 1 would ignore `docker stop`
# and get killed after 10 s. tini runs as PID 1 and passes signals on to node.
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "server.js"]
