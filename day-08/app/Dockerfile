# Based on the Dockerfile from the Day 8 page. Changes:
# - USER 1000 instead of USER node: with runAsNonRoot the kubelet must verify that the user isn't
#   root, and it can only do that with a numeric UID. "node" makes the pod fail to start.
# - Only app.js is copied, not the whole build context.
# - The npm cache is not kept in the image.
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
