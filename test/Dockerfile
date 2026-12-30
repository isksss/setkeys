ARG BASE=debian:stable-slim
FROM ${BASE}
RUN if command -v apt-get >/dev/null; then \
      apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates cron curl openssh-client openssh-server openssl procps python3 bsdutils util-linux; \
    else \
      dnf install -y --allowerasing \
        cronie curl diffutils openssh-clients openssh-server openssl procps-ng python3 util-linux; \
    fi
COPY . /src
CMD ["/src/test/e2e.sh"]
