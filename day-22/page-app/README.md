# Scaffolding for the page's Skaffold and Tilt configs

The page's `skaffold.yaml` and `Tiltfile` build an image `myapp` from a `Dockerfile` and deploy
`k8s/*.yaml` with a Service `myapp` in the namespace `demo`, but the page has no such app.
These files are the smallest app that fits them, so `verify-page.sh` can run the page's configs
unchanged. They are mine, not the page's.
