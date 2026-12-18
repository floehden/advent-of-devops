# Day 24 – Harden a Config

> **Challenge:** <https://devops-daily.com/advent-of-devops/day-24>
> **Difficulty:** Advanced · **Topic:** Security

For how Advent of DevOps works in general, see [Day 01](../day-01/README.md#about-advent-of-devops)
and the [day list](../README.md).

---

## Today's goal

A small web app on a kind cluster, hardened layer by layer, and a test for every layer that can
fail:

```
   https://localhost:9443      http://localhost:9080 (redirect only)
              │                          │
   ┌──────────┴──────────────────────────┴──────────┐  namespace production
   │ web: nginx 1.31 (Chainguard), TLS 1.2/1.3,     │  Pod Security "restricted"
   │      security headers, rate limits, GET/HEAD   │  + a non-root admission policy
   └──────────┬─────────────────────────────────────┘  default-deny NetworkPolicies
              │ :3000 (the only path to the app)
   ┌──────────┴─────────────────────────────────────┐
   │ app: Node.js 24 on distroless, admin token     │  2 replicas each, own user namespace,
   │      from a mounted Secret, no default         │  read-only root, no capabilities,
   └────────────────────────────────────────────────┘  no service account token
```

- **Images:** non-root, no shell, the app can't write its own code; no fixable HIGH/CRITICAL
  vulnerability in either.
- **Pods:** Pod Security `restricted` enforced, their own user namespace, read-only root
  filesystem, all capabilities dropped, no service account token.
- **Network:** default deny; only DNS, web → app, and traffic into web are allowed. No pod
  reaches the internet or the Kubernetes API.
- **nginx:** TLS 1.2 and 1.3 with forward-secret AEAD ciphers only (testssl.sh grade A+), the
  same security headers on every response, rate limits, small requests, GET and HEAD only.
- **No default credentials:** setup.sh generates the CA, the certificate and the admin token
  into `.state/`; the app refuses to start without a token or with a short one.

[verify.sh](verify.sh) checks all of it against the running cluster, [scan.sh](scan.sh) runs six
scanners that can each fail, and [mutate.sh](mutate.sh) breaks the hardening in seven ways to
show that verify.sh notices.

## Today's Challenge

### Description

Your infrastructure configurations have security issues: default passwords, overly permissive
access, missing security headers, and vulnerable settings. Apply security hardening to protect
against attacks.

### Task

Harden application and infrastructure configurations: apply security best practices, remove
default credentials, implement least privilege, add security headers, enable security features.

### Targets

- [x] No default credentials: no password, token or key in the repository or the images; the
  admin token is generated, at least 32 characters, and the app has no fallback
- [x] Principle of least privilege applied: non-root in a user namespace, no capabilities,
  read-only root filesystem, no service account token, default-deny network, files the app
  can't change
- [x] Security headers enabled: HSTS, CSP, X-Content-Type-Options, X-Frame-Options,
  Referrer-Policy, Permissions-Policy, COOP and CORP, on every response including errors and
  redirects
- [x] Unnecessary features disabled: no shell or package manager in either image, no server
  version, no directory listing, GET and HEAD only, no CORS, no TLS below 1.2
- [x] Security scans pass: hadolint, gitleaks, Trivy (images and config), kubesec, testssl.sh
  and npm audit, each with a threshold that can fail

### Sample app (from the page)

- [page/Dockerfile.insecure](page/Dockerfile.insecure): Ubuntu `latest` as root, root's
  password set to `password123`, sshd and sudo installed, `EXPOSE 1-65535`.
- [page/nginx.insecure.conf](page/nginx.insecure.conf): the version in the Server header,
  directory listing on, CORS for every origin, no security headers.

### Solution and validation (from the page)

- **Hardened Dockerfile** ([page/Dockerfile.hardened](page/Dockerfile.hardened)): Node.js 24 on
  Alpine, a user with uid 1001, `npm ci --only=production`, `chmod -R 550 /app`, dumb-init, a
  health check, and the `docker run` flags to use with it.
- **Hardened nginx** ([page/nginx.conf](page/nginx.conf)): `server_tokens off` and
  `more_clear_headers`, six security headers in `http {}`, HSTS in `server {}`, rate limits,
  tiny buffers, TLS 1.2/1.3, OCSP stapling.
- **Kubernetes** ([page/hardened-deployment.yaml](page/hardened-deployment.yaml)): a service
  account with a token Secret, a Deployment with a restricted security context, and a
  NetworkPolicy.
- **Scripts**: [security-scan.sh](page/security-scan.sh) (Trivy, hadolint, kubesec and greps),
  [security-checklist.sh](page/security-checklist.sh),
  [apply-hardening.sh](page/apply-hardening.sh), [verify-security.sh](page/verify-security.sh)
  and [security-audit.sh](page/security-audit.sh).

## Key concepts

### Least privilege, one layer at a time

Each layer assumes the one above it has already failed:

| Layer | If an attacker gets code execution in the app … |
|---|---|
| image | … there is no shell, no package manager, and the app's own files belong to root |
| container | … they're uid 65532 with no capabilities, on a read-only root filesystem, and seccomp filters system calls |
| user namespace | … even root in the container is an unprivileged uid on the node, a different range per pod |
| service account | … there's no token to talk to the Kubernetes API, and the network wouldn't let them anyway |
| network | … the app can't reach the internet, other namespaces, or even web; only web can reach it |

### Pod Security Admission

Kubernetes' built-in admission check for pods. A namespace label picks a level (`privileged`,
`baseline`, `restricted`) and a mode (`enforce` rejects, `audit` logs, `warn` tells the client).
`restricted` requires non-root, no privilege escalation, all capabilities dropped and a seccomp
profile. One exception matters here: on Kubernetes 1.37, `restricted` doesn't require non-root
for pods with `hostUsers: false`, because root in such a pod isn't root on the node.

### Security headers and `add_header`

The headers tell the browser what not to allow: load resources from elsewhere (CSP), be framed
by another site (X-Frame-Options, `frame-ancestors`), guess content types (nosniff), use plain
HTTP again (HSTS), send the full URL to other sites (Referrer-Policy). In nginx, `add_header` is
inherited from the enclosing block **only if the current block has no `add_header` of its own**.
One `add_header` in `server {}` silently drops every header set in `http {}`. An include file
in each block avoids that.

### TLS: what you configure and what you get

nginx's `ssl_protocols` and `ssl_ciphers` say what nginx asks OpenSSL for, but OpenSSL decides
what it can do. A build can refuse more than the configuration allows (TLS 1.0, SHA-1), so a
test that tries to break the configuration has to pick something the library would still
accept.

### Scanners and what they can't see

| Scanner | Looks at | Can't see |
|---|---|---|
| hadolint | Dockerfile instructions | what the base image contains |
| gitleaks | files for keys and tokens | a weak password that doesn't look like a secret |
| Trivy image | packages in the image and their CVEs | the configuration that runs it |
| Trivy config, kubesec | manifests and Dockerfiles | whether the cluster enforces any of it |
| testssl.sh | the running TLS endpoint | anything behind TLS |

None of them looks at what actually happens in the cluster: whether a root pod is admitted, a
NetworkPolicy is enforced, a header is on a 404. That's what verify.sh is for.

## Where our setup differs from the page

| | Page | Here | Why |
|---|---|---|---|
| App image | `node:24.22.0-alpine3.24` with `apk upgrade`, files owned by the app's user | built on `node:24-alpine`, run on distroless `nodejs24-debian13:nonroot`, files owned by root, all pinned by digest | no shell or npm at run time; the app can't change its code even without `--read-only` |
| nginx image | not named (`user nginx`, port 443) | Chainguard nginx 1.31.11 (Wolfi, OpenSSL 4.0) as uid 65532 on 8443 | the official and the unprivileged Alpine images all had fixable HIGH CVEs; see [What the tests found](#what-the-tests-found) |
| Headers | six in `http {}`, HSTS in `server {}` | an include file in every `server {}`, eight headers, a stricter CSP | the page's HSTS removes its other six; see [Comparison](#comparison-with-the-reference-solution) |
| TLS | two ECDHE GCM ciphers, OCSP stapling, `example.com` | Mozilla "intermediate", a local CA from setup.sh, `localhost` | testable locally; stapling needs a public CA |
| Pods | Deployment only, `runAsUser 1001` | Pod Security `restricted` on the namespace, an admission policy, `hostUsers: false` | the cluster enforces it, not only the manifest |
| Service account | `automountServiceAccountToken: false` plus a long-lived token Secret | no token, no Secret | the Secret undoes the first line |
| NetworkPolicy | one policy for the app, DNS via `name: kube-system`, 5432 and 443 out | default deny plus three policies, DNS via `kubernetes.io/metadata.name` | the page's DNS rule matches nothing on a stock cluster |
| Admin credential | not shown (`myapp-secrets`) | a 64-character token, generated, mounted as a file, checked at start | "no default credentials" includes the app's own |
| Scans | a script that exits 0 | [scan.sh](scan.sh): six scanners, each with a threshold | see [Comparison](#comparison-with-the-reference-solution) |
| AppArmor | – | not set | neither OrbStack nor kind on the GitHub runner has it; the kubelet rejects pods that ask for it |

## Tools

| Tool | Version | For |
|---|---|---|
| kind, kindest/node | v0.33.0, Kubernetes v1.37.0 | the cluster ([tools.sh](tools.sh) installs kind into `.bin` with a checksum) |
| kubectl | v1.37.3 | everything in the cluster |
| Docker | 29.8 (OrbStack) | images, scanners |
| Node.js | 24.24 (distroless) | the app |
| nginx | 1.31.11 with OpenSSL 4.0.4 (Chainguard) | web |
| hadolint, gitleaks, Trivy | v2.17.0, v8.30.1, 0.77.0 | scan.sh |
| kubesec, testssl.sh | v2.15.0, 3.2 | scan.sh (amd64 only, emulated on Apple silicon) |
| OpenSSL | 3.5 | CA, certificates, TLS checks |

## How to verify

```bash
cd day-24
./setup.sh                 # kind, cluster, CA and certificate, admin token, images, manifests (about 2 min cold)
curl --cacert .state/tls/ca.crt https://localhost:9443/api/hello

./verify.sh                # 67 checks, about 1½ minutes
./scan.sh                  # 12 checks, about 2½ minutes on Apple silicon
./mutate.sh root-user      # then ./verify.sh must fail; also page-headers, weak-tls,
./mutate.sh restore        #   open-network, sa-token, weak-token

./setup.sh down            # delete the cluster (.state stays)
./verify-page.sh           # the page's files on their own cluster, about 1½ minutes
```

Requires Docker, curl, jq, openssl and python3. kubectl must be installed; setup.sh installs kind.

---

## My solution

### Files

| File | What |
|---|---|
| [app/](app/) | the Node.js app (no dependencies), its tests and Dockerfile |
| [web/](web/) | nginx config, [security headers](web/security-headers.conf), the static site and error pages, Dockerfile |
| [k8s/](k8s/) | namespace with Pod Security labels, [admission policy](k8s/admission-policy.yaml), [NetworkPolicies](k8s/networkpolicies.yaml), app and web |
| [kind-config.yaml](kind-config.yaml), [tools.sh](tools.sh) | the cluster, kind pinned by checksum |
| [setup.sh](setup.sh) | cluster, secrets into `.state/` (ignored by git), images, manifests; `down` |
| [verify.sh](verify.sh), [mutate.sh](mutate.sh) | the checks; break the hardening on purpose |
| [scan.sh](scan.sh) | hadolint, gitleaks, Trivy, kubesec, testssl.sh, npm audit |
| [verify-page.sh](verify-page.sh), [page-app/](page-app/) | run the page's files; the smallest app that fits its Dockerfile |
| [page/](page/) | the page's code blocks, unchanged |

### Design decisions

- **The cluster enforces, the manifest only asks.** A securityContext in a manifest protects
  that manifest. Pod Security on the namespace and the admission policy reject the next pod
  someone writes without one, and verify.sh tries exactly that.
- **No shell anywhere.** Distroless for the app, Chainguard for nginx. Without a shell an
  attacker can't simply run commands, and neither can a health check; Kubernetes probes cover
  that. verify.sh checks from outside with ephemeral containers instead of `kubectl exec`.
- **Secrets are files, generated locally.** The CA key, the server key and the admin token are
  created by setup.sh into `.state/` (mode 700, ignored by git) and mounted read-only into the
  pods. They never appear in the environment, in `kubectl describe`, or in the images.
- **Fail closed.** The app refuses to start without a token or with one shorter than 32
  characters; it doesn't fall back to a default.
- **Headers in one file.** [security-headers.conf](web/security-headers.conf) is included in
  every `server {}`, so the inheritance rule can't drop them, and verify.sh checks them on 200,
  301, 401, 404, 405, 413 and 429.
- **A test for every "can't".** Every blocked path in verify.sh has an allowed path next to it
  (DNS works, web reaches app), so a broken probe can't pass as isolation.

### Results

On a MacBook (Apple silicon, OrbStack 29.8), `verify.sh` passes **67 of 67** in about
1½ minutes and `scan.sh` passes **12 of 12** in about 2½ minutes.

| Section | Checks | What |
|---|---|---|
| images | 7 | both run as 65532 and have no shell; the app can't write its code; no token or a short one: the app doesn't start |
| cluster | 15 | Pod Security `restricted`: privileged and root pods rejected; root with `hostUsers: false` and a root `kubectl debug` container rejected by the admission policy; 2 ready replicas and a complete rollout each; every container's securityContext, user namespaces, no token, no secret in env, no service links, token mounted read-only |
| network | 11 | from another namespace web answers and the app doesn't; a pod without its own policy resolves names but reaches neither; app and web: no internet, no Kubernetes API; the app can't reach web, web reaches the app |
| tls | 10 | certificate valid for localhost; TLS 1.3 and 1.2 yes, 1.1 and 1.0 no; AEAD yes, CBC (SHA-1 and SHA-256) and non-forward-secret no; HTTP redirects to HTTPS on the same host and path |
| http | 21 | all eight headers on 200, 301, 401, 404, 405, 413 and 429; no version, no X-Powered-By, no CORS; no listing, dot files and backups 404; TRACE 405; a 6 KiB cookie works |
| admin | 3 | no token 401, wrong token 401, the generated token 200 |

| Scan ([scan.sh](scan.sh)) | Result |
|---|---|
| hadolint | both Dockerfiles: no warning |
| gitleaks | no secret in the 47 files git commits; finds the CA key in `.state` (control) |
| Trivy, images | app: 41 findings, 1 HIGH without a fix; web: 0 |
| Trivy, config | no HIGH/CRITICAL in 7 Dockerfiles and manifests (one LOW, see below) |
| kubesec | score 16 for both Deployments (minimum 10); advice left: AppArmor |
| testssl.sh | grade **A+** (score 96); one HIGH, allowed: no CRL/OCSP for a local CA |
| npm audit | 0 vulnerabilities (the app has no dependencies) |

**Mutations** ([mutate.sh](mutate.sh)), each with verify.sh afterwards:

| Mutation | Failed checks |
|---|---|
| `root-user`: the app runs as uid 0 | 1: the rollout never completes, because the admission policy rejects the new pods |
| `no-policy`: the admission policy's binding deleted | 2: a root pod with `hostUsers: false` and a root debug container are admitted |
| `page-headers`: the page's layout, headers in `http {}`, HSTS in `server {}` | 9: seven headers missing on every status code |
| `weak-tls`: TLS 1.0/1.1 and CBC ciphers allowed | 1: CBC with SHA-256 accepted (OpenSSL refuses the rest anyway, see below) |
| `open-network`: `default-deny` and the app's policy deleted | 1: the app is reachable from another namespace |
| `sa-token`: the app mounts its service account token | 1: a pod with a token |
| `weak-token`: the admin token is `password123` | 1: the rollout never completes, because the app refuses the token |

After `restore`, 67 of 67 again. In `root-user` and `weak-token` the old pods keep serving; only
the rollout check sees that the Deployment's pods don't run.

**CI** ([run 50359224268](https://github.com/floehden/advent-of-devops/actions/runs/50359224268),
GitHub runner, Ubuntu with kernel 7.0, all three jobs green; the cluster job took 23 minutes):

- verify.sh **67 of 67**, scan.sh **12 of 12** with the same numbers as on the Mac (Trivy 41 and
  0 findings, kubesec 16, testssl.sh A+ with score 96).
- The mutations failed 1, 2, 9, 1, 1, 1 and 1 checks, the same as on the Mac. After `restore`,
  67 of 67 again.
- verify-page.sh **41 of 41**.
- Four runs failed before that, each on something the Mac couldn't show: user namespaces in
  kind on a host with DMI data (two runs, see below), and two directories that a container
  running as another user couldn't use (see [My mistakes](#my-mistakes)).

### What the tests found

- **Pod Security `restricted` admits root pods in their own user namespace.** With
  `hostUsers: false`, the API server accepted a pod with `runAsUser: 0`, and the `root-user`
  mutation passed verify.sh in my first version: the securityContext check looked at the old
  pods. Root in such a pod maps to an unprivileged uid on the node (the two web pods run as
  3063087100 and 3897360380 there), so Kubernetes considers it safe. I still want non-root in
  production, so [admission-policy.yaml](k8s/admission-policy.yaml) brings the rule back, and
  verify.sh tries a root pod with `hostUsers: false`.
- **`kubectl debug` got past that policy too.** Ephemeral containers are added through their own
  subresource, `pods/ephemeralcontainers`, which neither the policy nor (with user namespaces)
  Pod Security checked: a busybox debug container in an app pod ran as `uid=0`. The policy now
  covers the subresource and the `ephemeralContainers` list, and verify.sh tries it. Side
  effect: the policy checks the whole list, so a pod that already has a root debug container
  accepts no further debug container until it's restarted.
- **The image's OpenSSL decides more than nginx's config.** Chainguard's nginx is built with
  OpenSSL 4.0, which refuses TLS 1.0, TLS 1.1 and SHA-1 CBC ciphers even when nginx asks for
  them. My first `weak-tls` mutation enabled exactly those and passed verify.sh. The mutation
  now enables CBC with SHA-256/384, which OpenSSL still offers, and verify.sh has a check for it.
- **No base image with nginx and Alpine was clean.** Trivy, fixable HIGH/CRITICAL only:

  | Image | Fixable HIGH/CRITICAL |
  |---|---|
  | `nginxinc/nginx-unprivileged:1.29-alpine` (Day 23 used it; it's on Chainguard now too) | 77; the tag stopped at Alpine 3.23.4 |
  | `nginxinc/nginx-unprivileged:1.30.6-alpine` | 39 |
  | `nginxinc/nginx-unprivileged:1.31.7-alpine` | 33 |
  | Alpine 3.25 with Alpine's nginx 1.30.9 | 3, all busybox (CVE-2026-124747); the fixed package isn't published, even in edge, and nginx's package depends on busybox |
  | `cgr.dev/chainguard/nginx` (nginx 1.31.11, used here) | 0 (0 findings at all) |

  The app's distroless image has 41 findings, one HIGH (libc6, CVE-2026-146838) without a fix;
  scan.sh fails only on fixable ones.
- **Deleting the default deny didn't open egress.** The `open-network` mutation deletes
  `default-deny` and the app's policy, and only one check failed: the app is reachable from
  another namespace. Every pod could still only reach DNS, because the `dns` policy selects
  every pod for egress, and any policy that selects a pod for a direction isolates it in that
  direction. The ingress default deny is what protects the app.
- **The add_header pitfall is real, and verify.sh sees it everywhere.** With the page's layout
  (headers in `http {}`, HSTS in `server {}`) seven of eight headers are gone on every HTTPS
  response: 9 checks failed, one per status code.
- **kind breaks user namespaces on most Linux hosts.** On the GitHub runner no pod with
  `hostUsers: false` started: `error mounting "sysfs" to rootfs at "/sys": operation not
  permitted`. The kernel only mounts a new sysfs in a user namespace if nothing in the existing
  one is covered, and kind mounts its own `product_name` and `product_uuid` over the files in
  `/sys/devices/virtual/dmi/id` when the host has DMI data. An Azure VM has it, OrbStack's VM
  doesn't, so it worked on the Mac. setup.sh now removes those two mounts after creating the
  cluster; they only give each node a unique id for joining.
- **No AppArmor in kind, on the Mac or on the runner.** The kubelet rejects pods that ask for
  `appArmorProfile: RuntimeDefault` (status `AppArmor`, "AppArmor is not enabled on the host"),
  on OrbStack, whose kernel has none, and also inside kind's nodes on the Ubuntu runner. My
  manifests leave it out; kubesec still advises it. The page's Deployment asks for it, and its
  ReplicaSet then creates a new pod for each rejected one: 408 pods within about a minute on the
  Mac, 81 by the time verify-page.sh checked on the runner, for 3 replicas.
- **kindnet enforces policies a moment after a pod is ready.** A new busybox pod resolved names
  in its first second under a policy that blocks DNS; 3 s later it was blocked. verify.sh and
  verify-page.sh now wait 5 s after a probe pod is ready.
- **Scanners have gaps of their own.** testssl.sh's only HIGH finding is `cert_revocation`: a
  local CA publishes no CRL or OCSP address. scan.sh allows exactly that one. Trivy reports a LOW
  finding (DS-0026, no `HEALTHCHECK`) for the web image, which can't have one without a shell;
  the Kubernetes probes cover it. kubesec and testssl.sh only exist for amd64 and run emulated
  on Apple silicon.

### My mistakes

- **I trusted two mutations before running them.** `root-user` and `weak-tls` both passed
  verify.sh at first (see above). Without the mutations, I'd have shipped a check for non-root
  that the cluster no longer enforced, and a TLS check that tested the library instead of my
  configuration.
- **The admission policy missed ephemeral containers.** I wrote it for `containers` and
  `initContainers`, and only noticed the gap while writing this README. One test with
  `kubectl debug` confirmed it.
- **`COPY --chmod=0444` on a directory.** The flag also applies to the directory, and a
  directory without the x bit can't be entered: node couldn't load its own files
  (MODULE_NOT_FOUND). It's 0555 for `src/` now.
- **Flaky probes.** verify.sh's ephemeral probe containers sometimes landed in a pod that was
  already shutting down (the previous run's cleanup restarts both Deployments). It now picks a
  running pod without a deletion timestamp.
- **My checks of the page's files were wrong in six places on the first run**:
  - I assumed the page's hardened image would run, and wrote checks about what the app could do
    in it. It can't even read its own directory (see Comparison).
  - I tested the page's cookie limit with curl's default, HTTP/2, which gets no status code at all.
  - I expected the page's pods to fail on the image pull; AppArmor rejects them first.
  - My DNS check ran in the second before kindnet enforced the policy.
- **The wrong guess first on CI.** When user namespaces failed on the runner, I first lifted
  Ubuntu's AppArmor restriction on user namespaces (`kernel.apparmor_restrict_unprivileged_userns`),
  the better-known cause. It changed nothing; the extra logs I added in the same run (the node's
  `/sys` mounts) showed the real one.
- **Directories only I could use, twice.** verify.sh's short-token check put the token in a
  `mktemp -d` directory, mode 700. The app runs as uid 65532 and couldn't read it on Linux, so it
  refused to start for the wrong reason ("cannot read"), and the check, which looks for the
  length message, failed. In the next CI run testssl.sh, which runs as its own user, couldn't
  write its report into `results/`. OrbStack's file sharing allowed both; the runner didn't.
  Containers that run as another user need directories that user can use.
- **Smaller ones:** nginx's compiled-in error log path is read-only (fixed with `-e /dev/stderr`);
  `/assets/` returned 403, which tells a scanner the directory exists (now 404); `trivy config`
  with several targets is a fatal error, not a warning.

### Comparison with the reference solution

[verify-page.sh](verify-page.sh) runs the page's files unchanged, with the smallest app
that fits its Dockerfile ([page-app/](page-app/)). **41 of 41** checks pass, in about 80 seconds,
on its own kind cluster.

**The insecure files** are as bad as the page says: root with the password `password123`, sshd
and sudo, 65535 declared ports, 11 fixable HIGH/CRITICAL (Trivy), seven hadolint rules; nginx
shows its version, allows CORS from everywhere and lists `/backup/db-dump.sql`.

**The hardened Dockerfile doesn't produce an app that starts:**
- The build fails without a `logs/` directory in the app (`chmod -R 770 /app/logs`).
- With one, it builds, but `WORKDIR /app` creates the directory as root, and `chmod -R 550 /app`
  leaves others, including the app's own user, no access. `node server.js` ends with
  `Cannot find module '/app/server.js'`, with and without the page's `docker run` flags.
- The files inside belong to the app's user (`COPY --chown`), so with the directory fixed, the
  app could rewrite its own code unless the container runs `--read-only`.
- The image keeps a shell and npm, and has 34 fixable HIGH/CRITICAL (busybox, tar, undici …):
  "security scans pass" doesn't hold.

**The hardened nginx.conf** doesn't load: `more_clear_headers` needs a module the official image
doesn't have. Without that one line:
- `add_header` for HSTS in `server {}` drops all six headers from `http {}`. The page's HTTPS
  responses carry HSTS only.
- `large_client_header_buffers 2 1k` rejects a 1.5 KiB cookie: 400 over HTTP/1.1, and over HTTP/2,
  as browsers use it, a reset connection without any status. Ordinary session cookies are about
  that size.
- `listen 443 ssl http2` is deprecated, and `ssl_stapling` is ignored for a certificate without
  an OCSP address.
- The HTTP redirect sends every host to `example.com`.

**The Kubernetes manifest:**
- `kubectl apply` fails: the namespace `production` isn't created anywhere.
- `automountServiceAccountToken: false`, and then a `kubernetes.io/service-account-token` Secret
  that holds a long-lived token for the same account.
- No pod starts: the kubelet rejects them for AppArmor (on the Mac and on the runner), and the
  ReplicaSet keeps replacing them. Behind that, `imagePullPolicy: Always` would try to pull
  `myapp:1.0.0` from Docker Hub although it's on the node, and the Secret `myapp-secrets` isn't
  shown; verify-page.sh checks the pull for hosts with AppArmor, but neither of mine got there.
- The NetworkPolicy's DNS rule selects namespaces labelled `name: kube-system`. No namespace has
  that label unless someone adds it, so DNS is blocked; with the label, it works.
- "Allow external HTTPS" uses `namespaceSelector: {}`, which means pods in any namespace, not
  the internet: 1.1.1.1:443 is blocked.

**The scripts:**
- `security-scan.sh` exits 0 when none of its scanners is installed. Its grep for default
  passwords finds its own pattern, and it reports world-writable files when there are none,
  because it tests `find`'s exit code instead of its output.
- `security-checklist.sh` fails "No default credentials" on its own grep pattern and "Network
  policy defined" because it looks for `k8s/networkpolicy.yaml`. It passes "Minimal EXPOSE"
  for `EXPOSE 1-65535`, because it counts lines.

What the page gets right: the list of what to harden is complete, the security headers are the
right ones, TLS 1.2/1.3 with ECDHE AEAD ciphers is the right choice, and the Deployment's
securityContext (non-root, read-only root, drop ALL, seccomp) is exactly what Pod Security
`restricted` asks for.

### Learnings

- **Hardening needs a test that tries the attack.** Every check in verify.sh asks the cluster
  or the server, not the file: a root pod is rejected, a blocked port is blocked, a header is on
  a 404. The manifests and nginx.conf looked right in every version, including the broken ones.
- **Features change the rules under you.** User namespaces made Pod Security relax its non-root
  rule, and an OpenSSL build refused things my config allowed. Both made a test pass for the
  wrong reason; only the mutations showed it.
- **Least privilege is several small layers.** None of them is hard alone: a distroless image,
  a securityContext, `hostUsers: false`, no token, default deny. Together they leave an attacker
  with code execution in the app almost nothing to do.
- **"Security scans pass" means nothing without a threshold.** The page's scan script can't
  fail. scan.sh fails on fixable HIGH/CRITICAL, on any hadolint warning, on any secret, below a
  kubesec score and below grade A, and each allowance (one testssl.sh finding) is named.
- **Choose the base image by scanning it.** The obvious choice (the official unprivileged nginx
  on Alpine) had 33 to 77 fixable HIGH/CRITICAL findings; a minimal image had none.

## Resources

- [Kubernetes: Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
- [Kubernetes: User namespaces](https://kubernetes.io/docs/concepts/workloads/pods/user-namespaces/)
- [Kubernetes: Validating Admission Policy](https://kubernetes.io/docs/reference/access-authn-authz/validating-admission-policy/)
- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/)
- [nginx: add_header](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header)
- [Mozilla SSL Configuration Generator](https://ssl-config.mozilla.org/)
- [OWASP Secure Headers Project](https://owasp.org/www-project-secure-headers/)
- [CIS Benchmarks](https://www.cisecurity.org/cis-benchmarks)
- [distroless](https://github.com/GoogleContainerTools/distroless),
  [Chainguard images](https://images.chainguard.dev/)
- [hadolint](https://github.com/hadolint/hadolint), [gitleaks](https://github.com/gitleaks/gitleaks),
  [Trivy](https://trivy.dev/), [kubesec](https://kubesec.io/), [testssl.sh](https://testssl.sh/)
