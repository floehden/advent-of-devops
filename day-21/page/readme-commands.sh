# Install dependencies
npm install

# Copy environment variables
cp .env.example .env

# Run the application
npm start

# Build image
docker build -t myapp:latest .

# Run container
docker run -p 3000:3000 myapp:latest

# Deploy to Kubernetes
kubectl apply -f k8s/

# Check status
kubectl get pods

# Run in development mode
npm run dev

# Run tests
npm test

# Run tests in watch mode
npm run test:watch

# Lint code
npm run lint

# Format code
npm run format

# Build for production
npm run build

# Unit tests
npm test

# Integration tests
npm run test:integration

# E2E tests
npm run test:e2e

# Coverage report
npm run test:coverage

