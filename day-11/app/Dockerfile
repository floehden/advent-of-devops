# Same pattern as Day 8: production dependencies only, numeric non-root user (runAsNonRoot needs a
# numeric UID to verify), only app.js copied.
FROM node:24-alpine

ENV NODE_ENV=production
WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY app.js ./

EXPOSE 3000

# uid 1000 is the "node" user of the base image
USER 1000

CMD ["node", "app.js"]
