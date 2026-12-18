# One image for the API and the worker; compose.yaml picks the command.
FROM python:3.14-slim@sha256:03d49e06b761277805c529646a538515c22d7b1e2240fc62b704b0e027a2ae2e

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --require-hashes --no-deps -r requirements.txt \
 && useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin app

COPY src/ ./
USER 10001
CMD ["python", "api.py"]
