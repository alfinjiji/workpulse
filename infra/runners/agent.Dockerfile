# wp-agent image. Build context: packages/ (the agent depends on ../workpulse_core by path);
# the Makefile does this:
#   docker build -f infra/runners/agent.Dockerfile -t workpulse-agent:local packages
# agent.Dockerfile.dockerignore keeps the context to pubspecs and lib/bin sources.
FROM dart:stable AS build
WORKDIR /src/workpulse_runner_agent
COPY workpulse_core/pubspec.yaml /src/workpulse_core/
COPY workpulse_runner_agent/pubspec.yaml workpulse_runner_agent/pubspec.lock ./
RUN dart pub get
COPY workpulse_core/lib /src/workpulse_core/lib
COPY workpulse_runner_agent/ ./
RUN mkdir -p /out && dart pub get --offline && dart compile exe bin/wp_agent.dart -o /out/wp_agent

FROM docker:cli AS dockercli

FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/*
# Static docker CLI; the agent drives the host daemon through the mounted /var/run/docker.sock.
COPY --from=dockercli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=build /out/wp_agent /usr/local/bin/wp_agent
# The agent runs as the host user (compose `user:`); HOME only holds the docker CLI's config.
ENV HOME=/tmp \
    WP_AGENT_CONFIG=/config/config.json \
    WP_AGENT_STATUS=/state/status.json
ENTRYPOINT ["/usr/local/bin/wp_agent"]
