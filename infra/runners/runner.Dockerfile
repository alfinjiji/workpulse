# Ephemeral GitHub Actions runner for WorkPulse runner hosts.
#
# Ubuntu 22.04 on purpose: release builds must link against 22.04's glibc so the .deb installs on
# 22.04 and newer (see .github/workflows/release.yml, runs-on: ubuntu-22.04).
#
# Started by wp-agent next to a per-slot docker:dind; never run it with host bind mounts.
#   docker build -f runner.Dockerfile -t workpulse-runner:22.04 .
# Pinned by digest (multi-arch index); bump with `docker buildx imagetools inspect ubuntu:22.04`.
FROM ubuntu:22.04@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb

# Bump both together: https://github.com/actions/runner/releases (sha256 of actions-runner-linux-x64-*.tar.gz).
# Runners are started with --disableupdate, and GitHub stops accepting runners that are too old,
# so rebuild with a current version every few months.
ARG RUNNER_VERSION=2.338.2
ARG RUNNER_SHA256=baebf204307bac6193480852732f0aba2ae97b6c5597c244f4d5558390147c40
# gid the per-slot dind daemon hands its unix socket to (supervisor.dart: runnerDockerGid).
ARG DOCKER_GID=2375

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ=Etc/UTC \
    ImageOS=ubuntu22 \
    RUNNER_TOOL_CACHE=/opt/hostedtoolcache \
    AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Base tools, Flutter Linux desktop build deps, and what the current workflows apt-get install.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl wget git git-lfs gnupg lsb-release sudo tzdata locales \
      unzip zip xz-utils jq file python3 openssh-client rsync less \
      build-essential clang cmake ninja-build pkg-config \
      libgtk-3-dev libsecret-1-dev libx11-dev libxi-dev liblzma-dev libstdc++-12-dev \
 && locale-gen en_US.UTF-8 \
 && rm -rf /var/lib/apt/lists/*

# Docker CLI + buildx + compose (talks to the slot's dind) and the GitHub CLI (release workflow).
RUN install -m 0755 -d /etc/apt/keyrings \
 && curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" \
      > /etc/apt/sources.list.d/docker.list \
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /etc/apt/keyrings/githubcli.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends docker-ce-cli docker-buildx-plugin docker-compose-plugin gh \
 && rm -rf /var/lib/apt/lists/*

# Non-root `runner` user (uid 1001 like the hosted images) with passwordless sudo, so workflow
# steps can `sudo apt-get install`.
RUN groupadd --gid "${DOCKER_GID}" docker \
 && useradd --create-home --uid 1001 --shell /bin/bash --groups sudo,docker runner \
 && echo 'runner ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/runner \
 && chmod 0440 /etc/sudoers.d/runner \
 && echo 'Defaults env_keep += "DEBIAN_FRONTEND"' > /etc/sudoers.d/env-keep \
 && chmod 0440 /etc/sudoers.d/env-keep

# Official actions runner, checksum verified.
RUN mkdir -p /home/runner/actions-runner /home/runner/_work /opt/hostedtoolcache \
 && curl -fsSL -o /tmp/runner.tar.gz \
      "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" \
 && echo "${RUNNER_SHA256}  /tmp/runner.tar.gz" | sha256sum -c - \
 && tar -xzf /tmp/runner.tar.gz -C /home/runner/actions-runner \
 && rm /tmp/runner.tar.gz \
 && /home/runner/actions-runner/bin/installdependencies.sh \
 && rm -rf /var/lib/apt/lists/* \
 && chown -R runner:runner /home/runner /opt/hostedtoolcache

# /var/run/docker.sock -> the slot's dind unix socket (named volume mounted at /dind-sock).
RUN ln -sf /dind-sock/docker.sock /var/run/docker.sock

COPY --chmod=0755 runner-entrypoint.sh /usr/local/bin/runner-entrypoint.sh

USER runner
WORKDIR /home/runner/actions-runner
ENTRYPOINT ["/usr/local/bin/runner-entrypoint.sh"]
