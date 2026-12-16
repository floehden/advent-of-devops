# Build context: day-19/ (both apps in one image).
#   node baseline.js  the page's app, unchanged
#   node server.js    the same API, /cpu on worker threads
FROM node:24-alpine
WORKDIR /app
ENV NODE_ENV=production
COPY app/package.json app/package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force
COPY app/server.js app/pool.js app/cpu-worker.js ./
COPY page/app.js ./baseline.js
USER node
EXPOSE 3000
HEALTHCHECK --interval=5s --timeout=2s --retries=10 CMD wget -qO- http://127.0.0.1:3000/health >/dev/null || exit 1
CMD ["node", "server.js"]
