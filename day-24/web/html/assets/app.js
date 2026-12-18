// No inline script: the Content-Security-Policy allows scripts from this origin only.
fetch('/api/hello')
  .then((r) => r.json())
  .then((j) => { document.getElementById('api').textContent = JSON.stringify(j, null, 2); })
  .catch((e) => { document.getElementById('api').textContent = String(e); });
