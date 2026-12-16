// BAD: Hardcoded secrets
const config = {
  database: {
    host: 'db.example.com',
    username: 'admin',
    password: 'SuperSecret123!',  // ❌ Hardcoded!
  },
  api: {
    key: 'sk-1234567890abcdef',   // ❌ Hardcoded!
    secret: 'my-api-secret'        // ❌ Hardcoded!
  }
};
