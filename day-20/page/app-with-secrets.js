// app-with-secrets.js
const { SecretsManagerClient, GetSecretValueCommand } = require('@aws-sdk/client-secrets-manager');

const client = new SecretsManagerClient({ region: 'us-east-1' });

async function getSecret(secretName) {
  try {
    const response = await client.send(
      new GetSecretValueCommand({
        SecretId: secretName,
      })
    );

    return JSON.parse(response.SecretString);
  } catch (error) {
    console.error('Error retrieving secret:', error);
    throw error;
  }
}

// Load secrets at startup
async function loadConfig() {
  const dbCredentials = await getSecret('prod/database/credentials');
  const apiCredentials = await getSecret('prod/api/key');

  return {
    database: {
      host: dbCredentials.host,
      username: dbCredentials.username,
      password: dbCredentials.password,
      database: dbCredentials.database,
    },
    api: {
      key: apiCredentials.api_key,
      secret: apiCredentials.api_secret,
    }
  };
}

// Use in application
async function main() {
  const config = await loadConfig();

  // Connect to database with loaded credentials
  const db = await connectToDatabase(config.database);

  // Use API credentials
  const apiClient = new APIClient(config.api);
}

main().catch(console.error);
