// Used by the image's HEALTHCHECK: exits 0 if /health answers 200 within 2 s.
const port = process.env.PORT || 3000;

try {
  const res = await fetch(`http://127.0.0.1:${port}/health`, {
    signal: AbortSignal.timeout(2000),
  });
  process.exit(res.ok ? 0 : 1);
} catch {
  process.exit(1);
}
