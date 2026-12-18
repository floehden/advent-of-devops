# Day 24: the web image. nginx on Chainguard's Wolfi-based image: no shell, no package manager,
# a non-root user (65532), and no known vulnerabilities when pinned. The official nginx images
# and Alpine's nginx package all carried HIGH findings in packages nginx doesn't need (README).
#
# Chainguard's free images only have a "latest" tag, so the digest is the version: update it
# on purpose and let scan.sh check the new one.
FROM cgr.dev/chainguard/nginx@sha256:7ff998da7f7fefcffe972025e06e69d1e4f351f37f51a512d2a0c22baeb8605a

LABEL org.opencontainers.image.source="https://github.com/floehden/advent-of-devops" \
      org.opencontainers.image.description="Day 24: hardened nginx"

# The image's own example site and server block are replaced; files belong to root and are
# read-only for the nginx user.
COPY --chown=0:0 --chmod=0444 nginx.conf security-headers.conf /etc/nginx/
COPY --chown=0:0 --chmod=0444 empty.conf /etc/nginx/conf.d/nginx.default.conf
COPY --chown=0:0 html/ /usr/share/nginx/html/

USER 65532:65532
EXPOSE 8080 8443
STOPSIGNAL SIGQUIT
ENTRYPOINT ["/usr/sbin/nginx"]
CMD ["-c", "/etc/nginx/nginx.conf", "-e", "/dev/stderr", "-g", "daemon off;"]
