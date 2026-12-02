# ====== Stage 1: Build the application ======
# Runs natively on the build machine: tsc output is plain JavaScript and works on any platform.
FROM --platform=$BUILDPLATFORM node:24-alpine AS build

WORKDIR /app

# Dependency files first: this layer only changes when dependencies change
COPY package.json package-lock.json ./

# Install all dependencies (TypeScript is a dev dependency),
# with npm's download cache kept between builds
RUN --mount=type=cache,target=/root/.npm \
    npm ci

# Source code last: a code change only reruns the steps from here on
COPY tsconfig.json ./
COPY src ./src

RUN npm run build

# ====== Stage 2: Create the final image ======
FROM node:24-alpine

WORKDIR /app

# Install production dependencies only (cached until dependencies change)
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm \
    npm ci --omit=dev

# Compiled app last, since it changes with every code change
COPY --from=build /app/dist ./dist

# Run as the unprivileged user that ships with the node image
USER node

EXPOSE 3000

CMD ["node", "dist/index.js"]
