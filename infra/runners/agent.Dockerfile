# wp-agent image. Build context: packages/ (the agent depends on ../workpulse_core by path);
# the Makefile does this:
#   docker build -f infra/runners/agent.Dockerfile -t workpulse-agent:local packages
# agent.Dockerfile.dockerignore keeps the context to pubspecs and lib/bin sources.
# Base images are pinned by digest (multi-arch index) so every host builds the same agent; bump
# them together (`docker buildx imagetools inspect <image:tag>`) and raise kAgentVersion.
FROM dart:3.14@sha256:95fd2a3dd39ad08ff210d749a63a241916037d1c38eb16251907e084c1e5205a AS build
WORKDIR /src/workpulse_runner_agent
COPY workpulse_core/pubspec.yaml /src/workpulse_core/
COPY workpulse_runner_agent/pubspec.yaml workpulse_runner_agent/pubspec.lock ./
RUN dart pub get
COPY workpulse_core/lib /src/workpulse_core/lib
COPY workpulse_runner_agent/ ./
RUN mkdir -p /out && dart pub get --offline && dart compile exe bin/wp_agent.dart -o /out/wp_agent

FROM docker:29-cli@sha256:f65e9c50deb9606383e317aabf6ea5336a5e81721ff038de7ec988b998a6336c AS dockercli

FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e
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
