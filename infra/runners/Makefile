# WorkPulse runner host. Run on the host itself (e.g. over SSH), from infra/runners.
#   make init     create ~/.config/workpulse-agent/config.json and .env from the examples
#                 (WorkPulse can do all of this over SSH instead: Deployments → Hosts → Install)
#   make up       build both images, start wp-agent (it keeps the runners alive)
#   make smoke    prove the dind wiring without GitHub (hello-world via dind, no host mounts, job limits)
#   make probe    print what wp-agent sees on this host (CPUs, RAM, disk, load, slots) as JSON
#   make status   print ~/.local/state/workpulse-agent/status.json
#   make logs     follow the agent's log
#   make down     stop the agent: deregisters runners, removes runner/dind containers (keeps tool caches)
#   make clean    down + remove every workpulse.agent=1 resource including the tool caches
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

CONFIG_DIR ?= $(HOME)/.config/workpulse-agent
STATE_DIR ?= $(HOME)/.local/state/workpulse-agent
RUNNER_IMAGE ?= workpulse-runner:22.04
AGENT_IMAGE ?= workpulse-agent:local
# The agent depends on ../workpulse_core, so its build context is packages/.
AGENT_SRC := ../../packages

export WP_UID := $(shell id -u)
export WP_DOCKER_GID := $(shell stat -c %g /var/run/docker.sock 2>/dev/null || echo 0)
export WP_CONFIG_DIR := $(CONFIG_DIR)
export WP_STATE_DIR := $(STATE_DIR)
export WP_AGENT_IMAGE := $(AGENT_IMAGE)

COMPOSE := docker compose -f compose.yml
LABEL := label=workpulse.agent=1

.PHONY: init up images smoke probe down logs status sweep clean check-env check-config

init:
	@mkdir -p "$(CONFIG_DIR)" "$(STATE_DIR)"
	@if [ ! -f "$(CONFIG_DIR)/config.json" ]; then \
	  cp config.example.json "$(CONFIG_DIR)/config.json"; \
	  echo "created $(CONFIG_DIR)/config.json from config.example.json: edit hostId, namePrefix and repos"; \
	fi
	@if [ ! -f .env ]; then \
	  (umask 077 && cp .env.example .env); \
	  echo "created .env (0600): put the runner PAT in WP_RUNNER_PAT"; \
	fi

# The PAT: $(CONFIG_DIR)/github.token (written by WorkPulse, preferred by the agent) or .env.
check-env:
	@tok="$(CONFIG_DIR)/github.token"; \
	if [ -s "$$tok" ]; then \
	  perm=$$(stat -c %a "$$tok"); [ "$$perm" = 600 ] || { echo "$$tok must be mode 0600 (is $$perm)"; exit 1; }; \
	else \
	  [ -f .env ] || { echo "no runner PAT: run 'make init' and add WP_RUNNER_PAT to .env (or install from WorkPulse)"; exit 1; }; \
	  perm=$$(stat -c %a .env); [ "$$perm" = 600 ] || { echo ".env must be mode 0600 (is $$perm): chmod 600 .env"; exit 1; }; \
	  grep -Eq '^WP_RUNNER_PAT=.+' .env || { echo ".env has no WP_RUNNER_PAT value"; exit 1; }; \
	fi

check-config:
	@[ -f "$(CONFIG_DIR)/config.json" ] || { echo "$(CONFIG_DIR)/config.json is missing: run 'make init'"; exit 1; }
	@mkdir -p "$(STATE_DIR)"

images:
	docker build -f runner.Dockerfile -t $(RUNNER_IMAGE) .
	docker build -f agent.Dockerfile -t $(AGENT_IMAGE) $(AGENT_SRC)

smoke: images
	docker run --rm --user "$(WP_UID):$(WP_DOCKER_GID)" -v /var/run/docker.sock:/var/run/docker.sock \
	  $(AGENT_IMAGE) --smoke-test --image $(RUNNER_IMAGE)

# Same view the running agent has (inside its container); reads config.json's capacity block.
probe: check-config
	@docker image inspect $(AGENT_IMAGE) >/dev/null 2>&1 || $(MAKE) --no-print-directory images
	@docker run --rm --user "$(WP_UID):$(WP_DOCKER_GID)" -v /var/run/docker.sock:/var/run/docker.sock \
	  -v "$(CONFIG_DIR):/config:ro" $(AGENT_IMAGE) --probe

up: check-env check-config images
	$(COMPOSE) up -d
	@echo "wp-agent started. 'make status' shows the runners, 'make logs' follows the agent."

# The agent deregisters its runners and removes its containers on SIGTERM (stop_grace_period 2m);
# the sweep then removes anything left over (e.g. if the agent was killed).
down:
	$(COMPOSE) down
	@$(MAKE) --no-print-directory sweep

sweep:
	@ids=$$(docker ps -aq --filter $(LABEL)); [ -z "$$ids" ] || docker rm -f -v $$ids >/dev/null
	@nets=$$(docker network ls -q --filter $(LABEL)); [ -z "$$nets" ] || docker network rm $$nets >/dev/null
	@vols=$$(comm -23 <(docker volume ls -q --filter $(LABEL) | sort) \
	                  <(docker volume ls -q --filter $(LABEL) --filter label=workpulse.kind=cache | sort)); \
	  [ -z "$$vols" ] || docker volume rm -f $$vols >/dev/null
	@echo "no runner or dind containers left (tool caches kept; 'make clean' removes them)"

clean: down
	@vols=$$(docker volume ls -q --filter $(LABEL)); [ -z "$$vols" ] || docker volume rm -f $$vols >/dev/null
	@echo "removed all workpulse.agent=1 volumes including tool caches"

logs:
	$(COMPOSE) logs -f --tail 200 agent

status:
	@f="$(STATE_DIR)/status.json"; [ -f "$$f" ] || { echo "no $$f yet (is the agent running?)"; exit 1; }; \
	  if command -v jq >/dev/null; then jq . "$$f"; else cat "$$f"; fi
