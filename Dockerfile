# Versions below are bumped automatically by Renovate (see renovate.json).
# Caddy images are tracked by the built-in Dockerfile manager; keep both tags in sync.
FROM caddy:2.11.9-builder AS builder

# renovate: datasource=git-refs depName=klzgrad/forwardproxy packageName=https://github.com/klzgrad/forwardproxy branch=naive
ARG FORWARDPROXY_COMMIT=e747854e78743dba85c039b38ed185fb11d93667

RUN xcaddy build \
    --with github.com/caddyserver/forwardproxy@caddy2=github.com/klzgrad/forwardproxy@${FORWARDPROXY_COMMIT}


FROM caddy:2.11.9-alpine

# renovate: datasource=github-releases depName=getsops/sops
ARG SOPS_VERSION=v3.13.3

RUN apk add --no-cache curl age \
    && curl -fLo /usr/local/bin/sops "https://github.com/getsops/sops/releases/download/${SOPS_VERSION}/sops-${SOPS_VERSION}.linux.amd64" \
    && chmod +x /usr/local/bin/sops

COPY --from=builder /usr/bin/caddy /usr/bin/caddy
COPY Caddyfile /etc/caddy/Caddyfile
COPY --chmod=755 entrypoint.sh /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
CMD ["caddy", "run", "--config", "/etc/caddy/Caddyfile", "--adapter", "caddyfile"]
