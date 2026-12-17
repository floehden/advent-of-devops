# Deployment

## Image

Every push to `main` builds and scans the image in CI. A tag `vX.Y.Z` publishes it:

```
ghcr.io/template-owner/project-template:X.Y.Z
```

with a signed build provenance attestation. Check it before deploying:

```bash
gh attestation verify oci://ghcr.io/template-owner/project-template:X.Y.Z --owner template-owner
```

The image runs as user 1000, has a `HEALTHCHECK`, a read-only root filesystem works, and it
stops cleanly on SIGTERM within 10 seconds.

## Running it

Configuration comes from environment variables (see the [README](../README.md#configuration)).
On Kubernetes, use `/health` for the liveness probe (the image's `HEALTHCHECK` isn't used there)
and set `runAsNonRoot: true`, `readOnlyRootFilesystem: true`.

## Repository settings

A repository created from a template gets the files only. Set these in the new repository:

- **Branch protection or a ruleset on `main`**: pull requests only, required checks
  "Hooks and template check", "Test (Node 22)", "Test (Node 24)", "Container image".
- **Pull requests**: squash merge only, delete branches after merge.
- **Security**: Dependabot alerts and security updates, secret scanning with push protection,
  private vulnerability reporting.
- **Packages**: after the first release, set the image's visibility (private by default).
