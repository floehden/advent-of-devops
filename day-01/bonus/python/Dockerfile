# Python variant (bonus): single stage, the interpreter has to ship with the app.
# Build: docker build -t advent-day1:python bonus/python
FROM python:3.12-alpine

# Create an unprivileged user to run the app
RUN addgroup -S -g 10001 app && adduser -S -u 10001 -G app app

WORKDIR /app
COPY app.py .

USER app
EXPOSE 8000

# -u: unbuffered output, so logs show up immediately in `docker logs`
ENTRYPOINT ["python", "-u", "app.py"]
