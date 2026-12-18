# Scaffolding for the page's files

The page's hardened Dockerfile builds a Node.js app (`server.js`, `healthcheck.js`,
`package.json`, `package-lock.json`) that the page doesn't show, and its nginx configs serve
files the page doesn't show either. These files are the smallest versions that fit, so
`verify-page.sh` can run the page's files unchanged. They are mine, not the page's.

- `app/`: an HTTP server on port 3000 with `/health` and `/ready`, and the `healthcheck.js` the
  page's `HEALTHCHECK` calls. No `logs/` directory: verify-page.sh adds one for a second build,
  because the page's Dockerfile runs `chmod -R 770 /app/logs`.
- `html/`: an index page and a `backup/` folder with a file in it, to see what directory listing
  shows.
