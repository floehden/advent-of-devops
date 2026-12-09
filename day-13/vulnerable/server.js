// The page doesn't show the app; this is the smallest one that uses its dependencies.
const express = require('express');
const _ = require('lodash');

const app = express();
const PORT = process.env.PORT || 3000;

app.use(express.json());

app.get('/health', (req, res) => res.json({ status: 'healthy' }));

app.get('/', (req, res) => res.send('Hello from the vulnerable app!'));

// Merges user input into a settings object. lodash 4.17.15 has known vulnerabilities, but not in
// merge() (fixed in 4.17.11): scanners report the package, whether the app calls the affected
// function or not.
app.post('/api/settings', (req, res) => res.json(_.merge({ theme: 'light' }, req.body)));

app.listen(PORT, () => console.log(`Server running on port ${PORT}`));
