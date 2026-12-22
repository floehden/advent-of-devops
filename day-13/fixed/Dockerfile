# syntax=docker/dockerfile:1
# Fixed Dockerfile: current LTS base pinned by version and digest, production dependencies from
# the lock file, no npm in the runtime image, a numeric non-root user, no secrets.
# Written out in both stages instead of an ARG: scanners don't resolve `FROM ${ARG}` (Checkov
# reported "no version tag"), and Dependabot/Renovate update literal FROM lines.
FROM node:26.15.1-alpine3.25@sha256:5f34ae846dc28d3666d2929d94301a3cf79ca946c36f467525ee869dfb171e33 AS deps
WORKDIR /app
COPY package.json package-lock.json ./
# Exactly the versions in the lock file, without devDependencies or install scripts.
RUN npm ci --omit=dev --ignore-scripts

FROM node:26.15.1-alpine3.25@sha256:5f34ae846dc28d3666d2929d94301a3cf79ca946c36f467525ee869dfb171e33
# npm isn't needed to run the app, and it brings its own dependencies: in node:26-alpine all
# HIGH findings (22) are in npm's bundled packages. The app is started with node directly.
# Alpine's fixes reach its package repository days before the base image is rebuilt (busybox
# CVE-2026-124747: fixed in 1.38.0-r12, node:26.15.1-alpine3.25 still ships r9). The digest pins
# everything else; this takes the OS fixes that exist today.
RUN apk upgrade --no-cache && rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx
ENV NODE_ENV=production
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY server.js package.json ./
# Numeric, so Kubernetes' runAsNonRoot can verify it. Above 10000, so it doesn't overlap with a
# user on the host if a container ever escapes; it needs no /etc/passwd entry.
USER 10001:10001
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=3s CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:3000/health"]
# Secrets (API_KEY, DB_PASSWORD) come from the runtime: a Kubernetes Secret, docker run --env-file,
# or a secret manager. Never ENV or ARG: both end up in the image metadata.
CMD ["node", "server.js"]
