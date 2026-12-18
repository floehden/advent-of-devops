# Day 24: the app image. Built and tested on node:24-alpine, run on distroless: no shell, no
# package manager, no npm, a non-root user. The app's files belong to root and are read-only
# for the user that runs it.

FROM node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund
COPY src/ src/
COPY test/ test/
RUN npm test

FROM gcr.io/distroless/nodejs24-debian13:nonroot@sha256:5fdb66b60fd1637afb585b529db7d4a3c58df77d6deecae93e6fb918844497fe
LABEL org.opencontainers.image.source="https://github.com/floehden/advent-of-devops" \
      org.opencontainers.image.description="Day 24: hardened app"
WORKDIR /app
COPY --from=build --chown=0:0 --chmod=0444 /src/package.json ./
# 0555, not 0444: --chmod also applies to the directory, and a directory without x can't be
# entered, so node couldn't load the files in it.
COPY --from=build --chown=0:0 --chmod=0555 /src/src/ ./src/
# nonroot = uid 65532 in distroless
USER 65532:65532
ENV NODE_ENV=production PORT=3000
EXPOSE 3000
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD ["/nodejs/bin/node", "-e", "fetch('http://127.0.0.1:3000/health').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
ENTRYPOINT ["/nodejs/bin/node"]
CMD ["src/server.js"]
