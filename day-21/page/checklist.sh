# 1. Repository is marked as template
# Check on GitHub repository settings

# 2. CI/CD workflows work
git push origin main
# Check GitHub Actions tab

# 3. Pre-commit hooks installed
git commit -m "test"
# Should run hooks

# 4. Docker build works
docker build -t test .
# Should succeed

# 5. Tests pass
npm test
# Should pass

# 6. Documentation complete
ls docs/
# Should have CONTRIBUTING.md, DEPLOYMENT.md, etc.
