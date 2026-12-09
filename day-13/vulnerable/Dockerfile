# Vulnerable Dockerfile
# Old version with known vulnerabilities
FROM node:14

WORKDIR /app

# Running as root (bad practice)
# No USER directive

COPY package*.json ./
RUN npm install  # May install vulnerable dependencies

COPY . .

EXPOSE 3000

# Sensitive info in environment (bad)
ENV API_KEY="super-secret-key-12345"
ENV DB_PASSWORD="password123"

CMD ["node", "server.js"]
