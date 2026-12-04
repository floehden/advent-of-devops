const express = require('express');
const app = express();

// Port from environment variable
const PORT = process.env.PORT || 3000;

app.get('/health', (req, res) => {
  res.json({ status: 'healthy' });
});

app.get('/', (req, res) => {
  res.send('Hello from fixed container!');
});

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});
