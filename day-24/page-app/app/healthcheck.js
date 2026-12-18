// Scaffolding: what the page's HEALTHCHECK runs.
fetch('http://127.0.0.1:3000/health').then((r) => process.exit(r.ok ? 0 : 1), () => process.exit(1));
