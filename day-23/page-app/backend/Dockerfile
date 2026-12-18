# Scaffolding: the backend the page's compose file builds. curl and nc are in it because the
# page's health check and test-network.sh call them.
FROM python:3.14-slim@sha256:03d49e06b761277805c529646a538515c22d7b1e2240fc62b704b0e027a2ae2e
RUN apt-get update && apt-get install -y --no-install-recommends curl netcat-openbsd \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --require-hashes --no-deps -r requirements.txt
COPY server.py worker.py ./
EXPOSE 3000
CMD ["python", "server.py"]
