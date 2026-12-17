# Day 20 – Secrets Management

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-20>
> **Difficulty:** Intermediate · **Topic:** Security

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

An app's database password and API key out of the code: kept in **AWS Secrets Manager**, synced
into **Kubernetes** by **External Secrets Operator**, **rotated** by a Lambda function, and read
by the app at runtime, so a rotation reaches it without a restart. Every access is in an audit log.

```
OpenTofu ── KMS key, 3 secrets (values write-only, never in the state), rotation function, IAM
                │
AWS Secrets Manager (LocalStack)                         PostgreSQL ("RDS")
  day20/database/app      ◄── rotation every 30 days ──►   roles app / app_clone (alternating)
  day20/database/rotator  ◄── read by the function only    role rotator (sets passwords)
  day20/api/key
        │ GetSecretValue every 15 s
        ▼
External Secrets Operator ──► Secret db-credentials ──► kubelet ──► files in /etc/secrets/db
  (kind cluster)              (encrypted in etcd,                     │
                               audit log: who, when)                  ▼
                                                     app: reads them per request, new pool on change
```

Everything runs locally: AWS on **LocalStack** with dummy credentials, the cluster on **kind**,
the database in a container on the same Docker network.

## Today's Challenge

### Description

The application has hardcoded passwords and API keys in configuration files and code. Implement
proper secrets management to protect sensitive credentials.

### Task

Set up secrets management for applications using Kubernetes and AWS.

### Requirements

1. Store secrets in AWS Secrets Manager
2. Use Kubernetes Secrets for container apps
3. Integrate External Secrets Operator
4. Rotate secrets automatically
5. Remove hardcoded credentials

### Targets

- [x] No hardcoded secrets in code or configs: gitleaks finds none in my files, and none of the
  values is in the OpenTofu state
- [x] Secrets stored securely: a customer-managed KMS key in Secrets Manager, encryption at rest in
  etcd, least privilege in IAM and RBAC
- [x] Automatic secret rotation configured: every 30 days, alternating users, tested by rotating
  twice under load
- [x] Applications read secrets at runtime: from files the kubelet updates; no restart
- [x] Audit logging enabled: the Kubernetes API server's audit log. CloudTrail isn't part of
  LocalStack's free edition, see [Differences](#where-our-setup-differs-from-the-page)

### Sample app (from the page)

[page/hardcoded-config.js](page/hardcoded-config.js): a config object with a database password and
an API key and secret in the code.

### Solution and validation (from the page)

- **Terraform** ([page/secrets.tf](page/secrets.tf)): two secrets, a `random_password` for the
  database, `rotation_rules` on the secret, and a read policy.
- **App** ([page/app-with-secrets.js](page/app-with-secrets.js)): loads both secrets with the AWS
  SDK at startup.
- **Kubernetes Secrets** ([page/create-secrets.sh](page/create-secrets.sh)) and a deployment that
  reads them as environment variables and a volume
  ([page/deployment-with-secrets.yaml](page/deployment-with-secrets.yaml)).
- **External Secrets Operator** ([page/secret-store.yaml](page/secret-store.yaml),
  [page/external-secret.yaml](page/external-secret.yaml)) with IRSA and a refresh every hour.
- **Vault Agent** injector ([page/vault-auth.yaml](page/vault-auth.yaml),
  [page/pod-with-vault.yaml](page/pod-with-vault.yaml)).
- **A rotation Lambda** ([page/rotation_lambda.py](page/rotation_lambda.py)) and a
  **.gitignore** ([page/page.gitignore](page/page.gitignore)).
- **Config from env vars** ([page/config.js](page/config.js)) and a **checklist**
  ([page/checklist.sh](page/checklist.sh)): a `git grep` for secrets, `list-secrets`, synced
  ExternalSecrets, `LastAccessedDate` for audit logging, and `RotationRules`.

## Key concepts

### A Kubernetes Secret isn't encrypted

`data:` in a Secret is base64, an encoding: `echo U3VwZXJTZWNyZXQxMjM= | base64 -d` is the page's
password. By default the API server stores Secrets in etcd in plain text too. What protects them:

- **Encryption at rest:** an `EncryptionConfiguration` for the API server
  ([setup.sh](setup.sh) writes one with a `secretbox` key; on a real cluster a KMS provider).
  verify.sh reads etcd directly: the value starts with `k8s:enc:secretbox:v1:`, and the password
  isn't in it.
- **RBAC:** who may `get` Secrets can read all of them in the namespace. The app may not; the kubelet
  mounts them for it.
- **The audit log** says who read or changed which Secret.

### Environment variable or file

A Secret as an environment variable is read **once**, when the container starts. A Secret as a
volume is a set of files the kubelet **updates** when the Secret changes (about a minute by default,
10 s in this cluster; never with `subPath`). Only the file can follow a rotation without a new pod.
The app has to read it again, not just at startup. Mine reads it per request and opens a new
connection pool when it changes.

### Rotation: single user or alternating users

Secrets Manager rotates in four steps, each a call to the rotation function: `createSecret` (a new
version, labeled AWSPENDING), `setSecret` (set the password in the database), `testSecret` (log in
with it), `finishSecret` (move AWSCURRENT to it).

- **Single user** (the page): the function changes the password of the user everyone is logged in
  as. From `setSecret` on, every client that still has the old password fails, until it gets the new
  one: after the next refresh of External Secrets Operator (the page: an hour), and only after a
  restart for environment variables.
- **Alternating users** (mine, as in AWS's templates): two users, `app` and `app_clone`. A rotation
  sets a new password on the one *not* in use and makes that one current. The previous one keeps
  working until the rotation after next, which gives every client a whole rotation period to pick up
  the change. Changing passwords takes a separate role (`rotator`) in its own secret; the app's
  users can't.

### Secrets in Terraform state

Whatever a resource argument holds is in the state, in plain text: the page's
`random_password.database.result` and `secret_string` included. Since OpenTofu 1.11 (Terraform
1.11), there are two ways around that:

- An **ephemeral** resource or variable exists only during a run and is never written down.
- A **write-only** argument (`secret_string_wo`) passes such a value to the provider without
  storing it. Because the state keeps no value, a change has to be signaled with
  `secret_string_wo_version`.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| AWS | an account | LocalStack 4.14.0 with dummy credentials | no AWS account to use; nothing here can reach one |
| Database | `aws_db_instance.main` (not defined on the page) | PostgreSQL 18 in a container | rotation has to change a real password |
| Rotation | single user, `rotation_rules` on the secret | alternating users, `aws_secretsmanager_secret_rotation` | see [Key concepts](#rotation-single-user-or-alternating-users); the page's block doesn't exist |
| App reads | environment variables (and the SDK at startup) | files, per request | follows a rotation; `app-env` runs the page's way alongside for comparison |
| ESO auth | IRSA (`auth.jwt`) | LocalStack's dummy keys; the IAM role for EKS Pod Identity is in OpenTofu | no EKS |
| ESO refresh | 1 h | 15 s | so the demo is quick; alternating users makes 1 h safe too |
| Audit | `LastAccessedDate` | the API server's audit log (Metadata level) | CloudTrail is not in LocalStack's free edition; `LastAccessedDate` is a date, not a log |
| Vault | Agent injector | not done | not among the requirements; External Secrets Operator covers the same need and has a Vault provider too |
| Secrets in the state | `random_password`, `secret_string` | ephemeral password, `secret_string_wo` | |

## Tools

| Tool | Version | For |
|---|---|---|
| LocalStack | 4.14.0 | Secrets Manager, Lambda, KMS, IAM, CloudWatch Logs |
| OpenTofu, AWS provider | 1.13.11, 6.57.1 | secrets, KMS key, rotation function, IAM |
| kind, Kubernetes | 0.34-alpha (CI: 0.33), 1.37.0 | cluster with audit log and encryption at rest |
| External Secrets Operator | 2.15.0 (Helm chart) | Secrets Manager → Kubernetes Secrets |
| PostgreSQL | 18.1 | the database whose password rotates |
| Python, pg8000 | 3.13 (Lambda), 1.31.8 | rotation function |
| Node.js, pg | 24, 8.23.1 | app |
| gitleaks, Trivy | 8.30.1, 0.77.0 | secret scan, config scan |

## How to verify

```bash
cd day-20
(cd app && npm install && npm test)       # 6 tests: credentials from files and env
(cd terraform && tofu init && tofu test)  # 4 runs: IAM documents, KMS, rotation, validation

./setup.sh       # ~2 minutes: cluster, LocalStack, PostgreSQL, OpenTofu, roles, operator, app
./verify.sh      # 25 checks, ~1.5 minutes; rotates the app's secret twice
./mutate.sh page-env     # then ./verify.sh must fail; ./setup.sh repairs
./mutate.sh broad-iam

./setup.sh down  # deletes the cluster, the containers, the state and the local keys
```

---

## My solution

### Files

| File | What |
|---|---|
| [terraform/](terraform/) | KMS key, three secrets, rotation function and schedule, IAM for the function and the operator; [tests/unit.tftest.hcl](terraform/tests/unit.tftest.hcl) with a mocked provider |
| [rotation/lambda_function.py](rotation/lambda_function.py) | the rotation function: alternating users, each step safe to repeat |
| [app/](app/) | Node.js app: a visit counter in PostgreSQL; credentials from files (default) or env vars |
| [k8s/](k8s/) | namespace, SecretStore, ExternalSecrets, the app twice (files, env vars), the operator's Helm values, a prober for verify.sh |
| [cluster/](cluster/) | kind config (audit log, encryption at rest, 10 s kubelet sync) and the audit policy |
| [docker-compose.yml](docker-compose.yml) | LocalStack and PostgreSQL on the cluster's Docker network |
| [setup.sh](setup.sh), [verify.sh](verify.sh), [mutate.sh](mutate.sh) | build, check, break on purpose |
| [page/](page/) | the page's files, unchanged |

### Design decisions

- **No secret value in git, in the state, in a log or on a command line.**
  - Passwords are generated (an ephemeral resource, `get-random-password`) and go to Secrets
    Manager directly.
  - The API key is an ephemeral variable.
  - setup.sh passes values to `psql` and the AWS CLI through stdin and a temporary file, not as
    arguments, which `ps` would show.
  - verify.sh compares values by hash.
- **OpenTofu doesn't write the app's password.**
  - My first version did, write-only. After two rotations, the version it had written had no
    labels left, LocalStack deleted it, and `tofu plan` wanted to create it again.
  - That apply would have made a new password AWSCURRENT that no database knows, so the app, the
    operator's sync and the next rotation would all have failed.
  - AWS deletes unlabeled versions too, once a secret has more than 100 of them. On AWS this would
    have surfaced months later.
  - Now setup.sh writes the first value together with the database role, and after that only the
    rotation function does. The page's `secrets.tf` has the same problem.
- **Rotation enabled in a second apply.**
  - Enabling rotation rotates at once, so the database roles must exist first.
  - `rotate_immediately = false` would avoid that, but LocalStack 4.14 fails on it: RotateSecret
    returns an internal error, and OpenTofu retries until it times out.
- **The operator gets only what the app needs.**
  - The ExternalSecret maps five keys, not `masterarn` (where the rotator's secret is).
  - The operator's IAM policy names the app's secret and the API key, no wildcard.
- **Connections are renewed every minute** (`maxLifetimeSeconds: 60`).
  - An open PostgreSQL connection survives a password change.
  - Without renewal, the page's env-var app would keep working on old connections and fail only at
    the next restart or failover, which is more dangerous and harder to test.
- **The app has no API access**: no service account token, no RBAC on Secrets, a `restricted` pod
  security level, a read-only root filesystem.

### Results

On a MacBook (OrbStack). `setup.sh` from nothing takes 116 s, and `verify.sh` takes 94 s:
**25 of 25**.

| Check | Result |
|---|---|
| gitleaks, the page's code | 2 secrets: [hardcoded-config.js](page/hardcoded-config.js), [create-secrets.sh](page/create-secrets.sh) |
| gitleaks, my files | 0 in 33 files |
| OpenTofu state | none of the 5 secret values (current and previous app password, rotator, API key and secret) |
| Secrets Manager | all three secrets on the customer-managed KMS key; key rotation on |
| etcd | `k8s:enc:secretbox:v1:…`; the password isn't in it |
| RBAC | the app's service account can't `get` or `list` Secrets; no token mounted |
| IAM | operator: `GetSecretValue`/`DescribeSecret` on exactly two secrets; rotation function: writes only the app's |
| External Secrets | both `SecretSynced`; values equal AWSCURRENT (by hash); 5 keys, no `masterarn` |
| Rotation 1 | `app_clone` → `app`; both log in; host, port, dbname and masterarn kept |
| | the app switches after 13–21 s; the page's env-var app keeps working (its user still valid) |
| Rotation 2 | `app` → `app_clone` with a new password; the old one no longer logs in |
| | the app switches again; the env-var app **fails** once its connections are renewed |
| Under load | the app: 292 requests through both rotations, **0 failed** |
| `tofu plan` | no changes after two rotations |
| Audit log | the operator's writes to `db-credentials` with user and time; Secrets at Metadata level, the password isn't in it |

An earlier manual run with the prober over 2.5 minutes:

| | before | after rotation 1 | after rotation 2 |
|---|---|---|---|
| app (files) | 19 ok | 349 ok (`app_clone`, then `app` after ~9 s) | 418 ok (`app`, then `app_clone`) |
| app-env (the page's way) | 19 ok | 349 ok | 178 ok, then **240 failed** |

**CI** ([run 49926873441](https://github.com/floehden/advent-of-devops/actions/runs/49926873441),
arm64 GitHub runner): verify.sh 25 of 25. The app switched users 6 s and 0 s after the two
rotations; 301 requests, 0 failed. The env-var app failed 20 requests after rotation 2. Both
mutations make verify.sh fail with 2 checks each (`page-env`: 74 of 789 requests failed), and
after `setup.sh` repairs them it passes again.

### What the tests found

**The mutations.** Each must make verify.sh fail, and does; `setup.sh` repairs it, and verify.sh
passes again (25 of 25):

- `page-env`, the app reads env vars instead of files: **2 failed**. It doesn't switch users after
  the rotation, and 26 of 838 requests failed.
- `broad-iam`, the operator may read `day20/*`: **2 failed**. The IAM check fails, and `tofu plan`
  shows the policy as drift.

**My mistakes.**

- **The image's user.** `USER node` in the Dockerfile let no pod start: with `runAsNonRoot`,
  Kubernetes can't check a user name, only a number. Now `USER 1000:1000`.
- **File permissions.** The Secret volume with mode `0400` belongs to root, and the app runs as
  1000. Now `fsGroup: 1000` and `0440`. My error message said "missing" for "not readable"; it
  now says which.
- **A login check that couldn't fail.** The first version of the "old password no longer works"
  check connected to `localhost` inside the database container. The image trusts every local
  connection, whatever the password. The check now connects over the network, like the app does.

**The first CI run.** On the runner, no rotation happened at all, and verify.sh failed 4 checks.
LocalStack runs a function in a container of the function's architecture: arm64, which an x86
runner can't start ("Execution environment … timed out during startup"). Day 17 ran into the same
thing, and I didn't carry its fix over. The job now runs on an arm64 runner. setup.sh also didn't
notice: enabling rotation succeeded without a working function. It now checks that the first
rotation changed the user and stops if not.

**LocalStack.**

- `RotateSecret` with `RotateImmediately=false` fails with an internal error. OpenTofu retried it
  for 9 minutes before I stopped it.
- After `finishSecret`, the new version keeps AWSPENDING next to AWSCURRENT. The function
  doesn't depend on it: each step checks the version by its token.
- CloudTrail isn't emulated: "not included in your current license plan".

### Comparison with the reference solution

| | Page | Measured / mine |
|---|---|---|
| `secrets.tf` | `rotation_rules` inside `aws_secretsmanager_secret` | `tofu validate`: *Blocks of type "rotation_rules" are not expected here*. Rotation is a resource of its own, `aws_secretsmanager_secret_rotation` |
| Passwords in the state | `random_password.result` and `secret_string` | ephemeral password and `secret_string_wo`; none of the values is in my state |
| Terraform and rotation | the secret version stays managed by Terraform | its version loses its labels; once it's deleted, the next apply writes an unknown password as AWSCURRENT (see [Design decisions](#design-decisions)) |
| Rotation function | writes `{username, password}` in `createSecret` | `host` and `database` are lost. Tested: the page's own ExternalSecret (which maps `host`) then fails with `SecretSyncedError` |
| | single user, `execute_password_change` and `test_connection` not defined | alternating users; each step checks whether it already ran |
| App | env vars (`config.js`) or the SDK, both at startup | files per request; with env vars: 240 failed requests after the second rotation in the experiment above |
| `kubectl create secret --from-literal=password=…` | the password in the shell history and in `ps` | gitleaks flags it; mine: no secret on a command line |
| Deployment | mounts Secret `app-secrets`, which none of its steps creates | — |
| `.gitignore` | `*secret*`, `*credentials*` | ignores [secret-store.yaml](page/secret-store.yaml), [external-secret.yaml](page/external-secret.yaml) and [secrets.tf](page/secrets.tf): its own solution (and 3 of my files) can't be committed, measured with `git check-ignore` |
| Checklist 1 | `git grep -i "password\|secret\|api.key" … \| grep -v process.env` "should be empty" | never empty: 45 lines in the page's code (`getSecret`, `secretsmanager`), 22 in my app (`password` as a key name). gitleaks instead |
| Checklist 5, audit | `LastAccessedDate` | a date rounded to the day (`2026-12-16T01:00:00+01:00`): no who, no what. The audit log is CloudTrail on AWS, the API server's on Kubernetes |
| Checklist 6, rotation | `RotationRules` shown | rotation run twice, under load, with the result measured |

What the page gets right: Secrets Manager as the source of truth, External Secrets Operator instead
of copying values by hand, least-privilege IAM, rotation, and the list of don'ts (no secrets in git,
in logs, or shared between services).

### Learnings

- **Rotation is the test of a secrets setup.** Storing secrets is easy; a password that changes
  shows whether every reader really fetches it at runtime.
- **Rotate a user that isn't in use.** Alternating users give every client a whole rotation period
  to catch up. Single-user rotation breaks everyone who hasn't yet.
- **Environment variables don't change.** Fine for values that never do; for a rotated password,
  read a file and read it again.
- **base64 isn't encryption.** Encrypt Secrets in etcd and restrict who may read them.
- **Keep secrets out of the state.** Write-only arguments and ephemeral values make it possible.
  A managed resource that rotation changes behind Terraform's back is a time bomb.
- **Audit metadata, never content.** The audit policy logs Secrets at Metadata level; Request
  level would write every value into the log.
- **Test the check.** A login test against a database that trusts localhost, and a `git grep`
  that can never be empty, both look like checks.

---

## Resources

- [AWS Secrets Manager: rotation by Lambda function](https://docs.aws.amazon.com/secretsmanager/latest/userguide/rotate-secrets_lambda.html), [rotation strategies](https://docs.aws.amazon.com/secretsmanager/latest/userguide/rotation-strategy.html)
- [AWS Secrets Manager: rotation function templates](https://docs.aws.amazon.com/secretsmanager/latest/userguide/reference_available-rotation-templates.html)
- [Kubernetes: Secrets](https://kubernetes.io/docs/concepts/configuration/secret/), [encrypting data at rest](https://kubernetes.io/docs/tasks/administer-cluster/encrypt-data/), [auditing](https://kubernetes.io/docs/tasks/debug/debug-cluster/audit/)
- [External Secrets Operator: AWS Secrets Manager](https://external-secrets.io/latest/provider/aws-secrets-manager/)
- [OpenTofu: ephemeral resources and write-only arguments](https://opentofu.org/docs/language/ephemerality/)
- [OWASP: Secrets Management Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Secrets_Management_Cheat_Sheet.html)
- [gitleaks](https://github.com/gitleaks/gitleaks)
