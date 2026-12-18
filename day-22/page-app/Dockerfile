FROM node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f
WORKDIR /app
COPY package.json ./
COPY src ./src
EXPOSE 3000
CMD ["node", "--watch", "src/index.js"]
