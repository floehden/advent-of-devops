FROM node:24-alpine
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force
COPY credentials.js server.js ./
# numeric, so Kubernetes can verify runAsNonRoot (the image's "node" user is 1000)
USER 1000:1000
EXPOSE 3000
CMD ["node", "server.js"]
