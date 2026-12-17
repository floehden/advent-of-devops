# Contributing

## Setup

```bash
./scripts/setup.sh
```

It installs the dependencies and the git hooks. The hooks run on every commit (formatting,
linting, secrets, workflows), check the commit message, and run the tests before a push. To run
them on everything: `pre-commit run --all-files`.

## Workflow

1. Create a branch from `main`: `git switch -c feat/short-name`.
2. Change code and tests together. `npm test` fails below 80% coverage.
3. Commit with a [Conventional Commits](https://www.conventionalcommits.org/) message:
   `feat: add /ready endpoint`, `fix(config): accept port 0`, `docs: …`, `chore: …`.
   Breaking changes: `feat!: …` or a `BREAKING CHANGE:` footer.
4. Add a line to [CHANGELOG.md](../CHANGELOG.md) under "Unreleased" if users notice the change.
5. Push and open a pull request. CI must pass; one approval; squash merge.

Never commit secrets. `.env` is ignored; the hooks and CI run gitleaks. If a secret was pushed
anyway, rotate it first: removing it from the history doesn't make it secret again.

## Releasing

1. Move the "Unreleased" entries in [CHANGELOG.md](../CHANGELOG.md) to a new section
   `## [X.Y.Z] - YYYY-MM-DD`. Versions follow [Semantic Versioning](https://semver.org/).
2. `npm version X.Y.Z --no-git-tag-version`, commit (`chore(release): X.Y.Z`), merge.
3. Tag the merge commit and push the tag: `git tag vX.Y.Z && git push origin vX.Y.Z`.

The [release workflow](../.github/workflows/release.yml) checks that tag, `package.json` and the
changelog agree, runs the tests, publishes the image and creates the GitHub release.
