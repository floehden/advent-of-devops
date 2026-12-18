#!/usr/bin/env bash
# Breaks the hardening on purpose, to prove that verify.sh notices.
#
#   ./mutate.sh root-user      the app's pods run as root (Pod Security rejects them)
#   ./mutate.sh no-policy      no non-root admission policy: Pod Security alone
#   ./mutate.sh page-headers   the page's header layout: headers in http {}, HSTS in server {}
#   ./mutate.sh weak-tls       CBC ciphers (and TLS 1.0/1.1, which the image's OpenSSL refuses anyway)
#   ./mutate.sh open-network   no default deny, no policy for the app
#   ./mutate.sh sa-token       the app gets a service account token again
#   ./mutate.sh weak-token     the admin token is "password123"
#   ./mutate.sh restore        everything back as in the repository (runs setup.sh)
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PWD/.bin:$PATH"
CTX=kind-advent-day24
k() { kubectl --context "$CTX" -n production "$@"; }

# Build the web image from a changed copy of web/, load it, restart web.
web_with() {  # web_with PYTHON_EXPRESSION_ON_t
  local tmp
  tmp=$(mktemp -d)
  cp -R web/. "$tmp/"
  python3 -I -c "import sys; t=open(sys.argv[1]).read(); $1; open(sys.argv[1],'w').write(t)" "$tmp/nginx.conf"
  docker build -q -t day24-web:1 "$tmp" >/dev/null
  rm -rf "$tmp"
  kind load docker-image --name advent-day24 day24-web:1 >/dev/null
  k rollout restart deploy/web >/dev/null
  k rollout status deploy/web --timeout=120s >/dev/null || true
}

case "${1:-}" in
  root-user)
    k patch deploy app --type=json -p '[
      {"op":"replace","path":"/spec/template/spec/securityContext/runAsUser","value":0},
      {"op":"replace","path":"/spec/template/spec/securityContext/runAsNonRoot","value":false},
      {"op":"replace","path":"/spec/template/spec/containers/0/securityContext/runAsUser","value":0},
      {"op":"replace","path":"/spec/template/spec/containers/0/securityContext/runAsNonRoot","value":false}]' >/dev/null
    sleep 10
    ;;
  no-policy)
    kubectl --context "$CTX" delete validatingadmissionpolicybinding require-run-as-non-root >/dev/null
    ;;
  page-headers)
    web_with "t = t.replace('        include /etc/nginx/security-headers.conf;\n', '').replace('    server_tokens off;', '    server_tokens off;\n    include /etc/nginx/security-headers.conf;').replace('        limit_conn conn 20;', '        limit_conn conn 20;\n        add_header Strict-Transport-Security \"max-age=31536000\" always;')"
    ;;
  weak-tls)
    web_with "t = t.replace('ssl_protocols TLSv1.2 TLSv1.3;', 'ssl_protocols TLSv1 TLSv1.1 TLSv1.2 TLSv1.3;').replace('ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:', 'ssl_ciphers ECDHE-ECDSA-AES128-SHA256:ECDHE-ECDSA-AES256-SHA384:ECDHE-ECDSA-AES128-SHA:@SECLEVEL=0:ECDHE-ECDSA-AES128-GCM-SHA256:')"
    ;;
  open-network)
    k delete networkpolicy default-deny app >/dev/null
    ;;
  sa-token)
    k patch deploy app --type=json -p '[{"op":"replace","path":"/spec/template/spec/automountServiceAccountToken","value":true}]' >/dev/null
    k rollout status deploy/app --timeout=120s >/dev/null || true
    ;;
  weak-token)
    printf 'password123' | k create secret generic app-admin-token --from-file=admin-token=/dev/stdin \
      --dry-run=client -o yaml | k apply -f - >/dev/null
    k rollout restart deploy/app >/dev/null
    sleep 20
    ;;
  restore)
    ./setup.sh >/dev/null
    ;;
  *)
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
echo "${1}: applied"
