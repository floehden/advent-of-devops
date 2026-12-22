# Remediation plan

What the scans found in the page's sample ([`vulnerable/`](vulnerable/)), how each finding is fixed
in [`fixed/`](fixed/), and what remains open. Numbers are from `./security-scan.sh`; the full
reports are in the CI artifacts (`day-13-security-reports`).

## Policy

| Severity | Deadline | Enforced by |
|---|---|---|
| CRITICAL (any scanner) | fix or mitigate before release; in production within 7 days | gate: the build fails |
| HIGH with a fix available | before release; in production within 30 days | gate: the build fails |
| HIGH without a fix | track; check weekly whether a fix exists, mitigate if reachable | weekly scheduled scan; Trivy's "fixable HIGH" gate fails as soon as a fix appears |
| HIGH/CRITICAL misconfiguration | before merge | gate: the build fails |
| MEDIUM, LOW | with the regular dependency and base image updates | report only |
| Secret in code or image | rotate immediately, then remove | gate: the build fails |

An exception is a decision, so it's written next to the code it concerns, with the reason:
`#checkov:skip=<id>:<reason>` in Terraform, `checkov.io/skip<n>: <id>=<reason>` annotations in
Kubernetes. For Trivy, `.trivyignore` supports an expiry date (`CVE-2026-1234 exp:2027-01-31`), so
an accepted vulnerability comes back by itself. None is needed today.

## Findings and fixes

| # | Finding | Severity, tool | Fix | Status |
|---|---|---|---|---|
| 1 | Base image `node:14`: Debian 10 (end of life since 2024) and Node.js 14 (end of life since April 2023). 24 CRITICAL, 592 HIGH (Trivy); Grype adds 59 for the Node.js binary itself, which Trivy doesn't see | CRITICAL | `node:26.15.1-alpine3.25`, pinned by digest, plus `apk upgrade` at build time (since 21 December: busybox CVE-2026-124747 was fixed in Alpine's repository before any image had it); npm removed from the runtime image (all 22 HIGH findings of `node:26-alpine` were in npm's own dependencies) | ✅ fixed: Trivy 0 vulnerabilities |
| 2 | express 4.17.1 (body-parser, path-to-regexp, qs, send, serve-static), lodash 4.17.15 | 5 high, 3 low (npm audit) | express 5.3.0; lodash removed (the app only used `merge`, replaced by copying known keys); `npm ci --omit=dev --ignore-scripts` from the lock file | ✅ fixed: npm audit 0 |
| 3 | `ENV API_KEY=...`, `ENV DB_PASSWORD=...` | CRITICAL (Trivy DS-0031), Checkov, hadolint DL3064 | removed. Secrets are files from a Kubernetes Secret volume (`API_KEY_FILE`), never ENV or ARG | ✅ fixed. **Rotate both values**: they're readable in every copy of the old image (`docker inspect`, `docker history`), without the Dockerfile |
| 4 | Runs as root (no `USER`) | HIGH (Trivy DS-0002) | `USER 10001:10001`; pod: `runAsNonRoot`, read-only root filesystem, all capabilities dropped, seccomp `RuntimeDefault`, namespace enforces Pod Security `restricted` | ✅ fixed |
| 5 | `COPY . .` without `.dockerignore` | – (no scanner flags it) | `.dockerignore` as an allowlist: only `server.js`, `package.json`, `package-lock.json` | ✅ fixed. The old image contained the Dockerfile, the Terraform code, and once a 770 MB Terraform provider |
| 6 | No `HEALTHCHECK` | LOW (Trivy DS-0026) | added (Kubernetes uses its probes) | ✅ fixed |
| 7 | S3 bucket without encryption, versioning, logging, public access block | HIGH (Trivy AWS-0086/0087/0091/0093/0132), 8 Checkov checks | the Day 7 module: SSE-KMS with a customer-managed key, versioning, all public access blocks, ACLs disabled, HTTPS-only policy, lifecycle; access logs to a second bucket | ✅ fixed |
| 8 | Security group: TCP 0–65535 from 0.0.0.0/0 | HIGH (Trivy AWS-0107), Checkov | web tier: 443 from `allowed_cidr_blocks` only (a validation rejects `/0`); database: 5432 from the web tier's security group only; descriptions on every rule | ✅ fixed |
| 9 | RDS: public, unencrypted, password in the code | HIGH (Trivy AWS-0180, AWS-0080), Checkov, gitleaks | private subnets; storage, Performance Insights and the master secret encrypted with the key; `manage_master_user_password` (RDS generates the password into Secrets Manager: not in the code, not in the state); TLS required; 14 days of backups, deletion protection, final snapshot; IAM authentication; logs and enhanced monitoring; Multi-AZ | ✅ fixed. **Rotate `password123`**: it's in the Git history of any repo it was committed to, and in the Terraform state |
| 10 | Kubernetes: `:latest`, secrets as literal env values, root, no limits, `LoadBalancer` | HIGH (Trivy KSV-0014, KSV-0118); the literal secrets only by a custom gitleaks rule | fixed tag (the digest is set at deploy time), Secret volume, security context as in #4, requests and limits, probes, `ClusterIP`, NetworkPolicies (default deny, DNS and PostgreSQL egress only) | ✅ fixed |

## Open and accepted

| Item | Why it's open | Next step |
|---|---|---|
| busybox CVE-2026-38753, -38754, -38755 (HIGH, 9 Grype matches) | No fixed Alpine package yet. Trivy doesn't report them at all: Alpine's security database only lists vulnerabilities with a fix. The app doesn't use busybox; only the `HEALTHCHECK` (`wget`) and a debugging shell do | The weekly scan fails on Trivy's "fixable HIGH" gate when the fix ships: rebuild. If the shell isn't wanted, distroless is the alternative (measured: 1 HIGH with a fix pending, 14 HIGH in Grype, mostly "won't fix") |
| Checkov skips (7 in Terraform, 2 in Kubernetes) | Each has its reason in the code: cross-region replication and event notifications are per-use-case decisions (Day 7 module), `CKV_AWS_300` is a Checkov false positive (Day 7), the web security group is attached by compute outside this example, the image digest is set at deploy time, `imagePullPolicy: Always` isn't needed with a digest | Review when the setup grows (compute, a second region) |
| Log bucket uses SSE-S3 | S3 server access log delivery doesn't support SSE-KMS targets | none; it's private, versioned and HTTPS-only |
| Pinned versions go stale | The digest, express and the provider are pinned on purpose; nothing updates them automatically in this practice repo | In a real repo: Dependabot or Renovate for `docker`, `npm`, `terraform` and `github-actions`; the weekly scan is the safety net |
| Scanner blind spots | Measured today: values out of module conditionals, files that don't parse, literal secrets in Kubernetes env, the Node.js binary | Covered by `tofu test`, `tofu validate` and kubeconform as gates, a custom gitleaks rule, and Grype next to Trivy (README, "What the tools found") |
| Where secrets come from | The manifest expects a Secret `secure-app`; who creates it and how it's rotated isn't solved here | Day 20 (Secrets Management) |
| The vulnerable sample stays in Git | It's the input of the comparison, with the page's dummy values; CI scans it to prove the gates fail | none |
