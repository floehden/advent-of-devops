# Alpine variant: small, but still has a shell (BusyBox) for debugging.
# Build: docker build -t advent-day1:alpine .

# ---------- Stage 1: Build ----------
# Run the builder natively on the build machine and cross-compile for the target.
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS builder

# Set automatically by BuildKit from --platform (defaults to the host platform)
ARG TARGETOS TARGETARCH

# Set the working directory
WORKDIR /app

# Copy and download dependencies (cached as long as go.mod doesn't change)
COPY go.mod ./
RUN go mod download

# Copy only the source code
COPY *.go ./

# Build a fully static, stripped binary for the target platform
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w" -o main .

# ---------- Stage 2: Run ----------
FROM alpine:3.22

# Create an unprivileged user to run the app
RUN addgroup -S -g 10001 app && adduser -S -u 10001 -G app app

# Copy the binary from the builder stage
COPY --from=builder /app/main /main

USER app

# Expose the port the app runs on
EXPOSE 8000

# Run the application
ENTRYPOINT ["/main"]
