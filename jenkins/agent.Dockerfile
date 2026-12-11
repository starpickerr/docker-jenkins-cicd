FROM docker:29-cli AS docker-cli
FROM ghcr.io/astral-sh/uv:0.11 AS uv

FROM jenkins/inbound-agent:jdk21

USER root
COPY --from=docker-cli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=docker-cli /usr/local/libexec/docker/cli-plugins/docker-buildx /usr/local/libexec/docker/cli-plugins/docker-buildx
RUN --mount=type=bind,from=uv,source=/uv,target=/tmp/uv \
    UV_PYTHON_BIN_DIR=/usr/local/bin UV_PYTHON_INSTALL_DIR=/opt/python \
    /tmp/uv python install --default 3.12

COPY --chmod=755 start-agent.sh /usr/local/bin/start-agent
USER jenkins
ENTRYPOINT ["/usr/local/bin/start-agent"]
