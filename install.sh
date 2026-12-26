#!/bin/sh
# ── PersonaForge installer (Podman-first; Docker also works) ─────────────────
#
#   curl -fsSL <this-url> | GHCR_TOKEN=<github-token> sh
#
# One command. No compose file to download, no data folder to create — the
# compose is embedded below and all storage is Docker/Podman-managed named
# volumes. The only input is GHCR_TOKEN (a GitHub token with read:packages,
# from an account that's a collaborator on the repo). Claude access (seat token or API key) goes
# in the first-run wizard in the browser, never on the command line.
#
# AUTO-GENERATED from docker-compose.release.yml by scripts/gen_installer.py —
# do not edit the embedded compose by hand; run the generator.
set -eu

REGISTRY="${PF_REGISTRY:-ghcr.io/tichomir}"
VERSION="${PF_VERSION:-latest}"
HOME_DIR="${PERSONAFORGE_HOME:-$HOME/.personaforge}"
PORT="${PORT:-3000}"
GHCR_USER="${GHCR_USER:-tichomir}"

say()  { printf '\033[1;36m▸ %s\033[0m\n' "$1"; }
die()  { printf '\033[1;31m✗ %s\033[0m\n' "$1" >&2; exit 1; }

# 1. Container engine — Podman preferred (daemonless, rootless, no Desktop license)
if command -v podman >/dev/null 2>&1; then
    ENGINE=podman
    # Point docker-compatible compose providers at Podman's own socket, so a
    # docker-compose provider doesn't try (and fail) to reach a Docker daemon
    # — the classic "Cannot connect to the Docker daemon" error on Podman boxes.
    _sock=$(podman info --format '{{.Host.RemoteSocket.Path}}' 2>/dev/null || true)
    if [ -n "$_sock" ]; then
        case "$_sock" in
            unix://*|npipe://*) export DOCKER_HOST="$_sock" ;;
            *) export DOCKER_HOST="unix://$_sock" ;;
        esac
    fi
    # Prefer podman-compose (talks to Podman directly); the `podman compose`
    # wrapper's provider varies by machine and may pick docker-compose.
    if command -v podman-compose >/dev/null 2>&1; then COMPOSE="podman-compose"
    elif podman compose version >/dev/null 2>&1; then COMPOSE="podman compose"
    else die "Podman found but no compose provider. Install it:  pip3 install podman-compose"
    fi
elif command -v docker >/dev/null 2>&1; then
    ENGINE=docker
    docker compose version >/dev/null 2>&1 && COMPOSE="docker compose" || COMPOSE="docker-compose"
else
    die "No container engine found. Install Podman (recommended: https://podman.io) or Docker, then re-run."
fi
say "Using $ENGINE ($COMPOSE)"

# 2. Log in to GHCR (images are private)
[ -n "${GHCR_TOKEN:-}" ] || die "Set GHCR_TOKEN to a GitHub token with the read:packages scope. e.g.  curl -fsSL <url> | GHCR_TOKEN=ghp_xxx sh"
say "Logging in to ghcr.io as $GHCR_USER"
printf '%s' "$GHCR_TOKEN" | $ENGINE login ghcr.io -u "$GHCR_USER" --password-stdin \
    || die "Registry login failed. Check the token (read:packages) and that the account is a collaborator."

# 3. Write the embedded compose (no download, no host data dir — named volumes)
mkdir -p "$HOME_DIR"
cat > "$HOME_DIR/docker-compose.release.yml" <<'COMPOSE_EOF'
# ── PersonaForge — RELEASE compose (prebuilt images, Docker-managed storage) ─
#
# A proper containerized product: pull prebuilt images from GHCR, and let Docker
# own ALL persistent state via NAMED VOLUMES. There is nothing to create on the
# host — no data folder, no config file, no source tree.
#
# Install on any machine:
#   echo <TOKEN> | docker login ghcr.io -u <github-username> --password-stdin
#   docker compose -f docker-compose.release.yml up -d
#   open http://localhost:3000        # paste your Anthropic key in the wizard
#
# Update:   docker compose -f docker-compose.release.yml pull && up -d --force-recreate
# Backup:   docker run --rm -v personaforge_pf_personas:/d -v "$PWD":/b alpine \
#               tar czf /b/personas.tgz -C /d .    (repeat per volume)
#
# Overridable: PF_REGISTRY (default ghcr.io/tichomir), PF_VERSION (default latest),
#              PORT (GUI host port, default 3000),
#              PROJECTS_DIR (folder for team projects, default managed storage),
#              PRODUCTS_DIR (existing products, read-only).
# Put them in a file named .env next to this one; updates leave it alone.
#
# On first boot the API container seeds the built-in roles/skills/tools and an
# empty config into the volumes. The data roots are relocated to /data/* (env
# vars below) so the volume mounts never shadow the baked Python source.
# ────────────────────────────────────────────────────────────────────────────

x-config-env: &config-path PERSONAFORGE_CONFIG_PATH=/data/config/personaforge.config.json

services:

  api:
    # Fast restarts: uvicorn's graceful shutdown blocks on the Telegram
    # long-poll (25 s in flight) — waiting is pointless, kill quickly.
    stop_grace_period: 3s
    image: ${PF_REGISTRY:-ghcr.io/tichomir}/persona-forge-api:${PF_VERSION:-latest}
    volumes:
      - pf_config:/data/config                       # personaforge.config.json (shared)
      - pf_personas:/data/personas                   # persona data + registry
      - pf_skills:/data/skill_library                # roles/tools/skills catalogue
      - pf_builder:/data/builder-memory              # builder action log
      - pf_knowledge:/app/knowledge
      - pf_pipeline_defs:/app/pipelines/definitions
      - pf_pipeline_runs:/app/pipelines/runs         # shared with runner
      - pf_roundtable_defs:/app/roundtables/definitions
      - pf_roundtable_runs:/app/roundtables/runs
      - pf_team_defs:/app/teams/definitions
      - pf_team_runs:/app/teams/runs
      - pf_survey_defs:/app/surveys/definitions
      - pf_survey_runs:/app/surveys/runs
      - pf_interview_defs:/app/interviews/definitions
      - pf_interview_runs:/app/interviews/runs
      - pf_scheduler:/app/scheduler/tasks
      - pf_multichat:/app/multi_chat/sessions
      - pf_valuepacks:/app/value_packs/manifests
      - pf_templates:/app/templates                  # shared with runner
      - pf_persona_git:/app/.persona-data.git
      # v0.8.1 — durable stores that previously lived in the container FS:
      # autopilot proposals/budget MUST survive container recreation; the
      # channels links (Telegram reply routing) and the notification bell
      # ride along for the same reason.
      - pf_autopilot:/app/autopilot/store
      - pf_channels:/app/channels/store
      - pf_notifications:/app/notifications/store
    environment:
      - OPENSSL_armcap=0   # Apple-M4 fix: see Dockerfile.api note
      - ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY:-}
      - OPENAI_API_KEY=${OPENAI_API_KEY:-}
      - SPRINT_RUNNER_URL=${SPRINT_RUNNER_URL:-http://runner:8002}
      - MCP_WORKSPACE_URL=${MCP_WORKSPACE_URL:-http://mcp-google-workspace:8000/mcp}
      # Operator MCP (mcp_server.py in the runner) phones home over the
      # container network — host.docker.internal needs a host-gateway mapping
      # that only the dev compose has.
      - PERSONAFORGE_SELF_URL=${PERSONAFORGE_SELF_URL:-http://api:8000}
      # Chat attachments: per-file char cap + budget across a session's files.
      - PERSONAFORGE_CHAT_FILE_MAX_CHARS=${PERSONAFORGE_CHAT_FILE_MAX_CHARS:-200000}
      - PERSONAFORGE_CHAT_FILES_TOTAL_MAX_CHARS=${PERSONAFORGE_CHAT_FILES_TOTAL_MAX_CHARS:-400000}
      - PERSONAFORGE_PERSONAS_DIR=/data/personas
      - PERSONAFORGE_SKILL_DATA_DIR=/data/skill_library
      - PERSONAFORGE_BUILDER_MEMORY_DIR=/data/builder-memory
      - *config-path
    depends_on:
      - runner
      - mcp-google-workspace
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 15s

  runner:
    image: ${PF_REGISTRY:-ghcr.io/tichomir}/persona-forge-runner:${PF_VERSION:-latest}
    volumes:
      # Claude Code CLI authenticates via ANTHROPIC_API_KEY (read from the shared
      # config volume) — no host ~/.claude needed.
      - pf_config:/data/config
      # Agile-team projects. Unset = managed storage. PROJECTS_DIR = absolute path
      # of a folder on this computer, to see and open the projects there. Agents
      # can change everything in that folder.
      - ${PROJECTS_DIR:-pf_projects}:/home/runner/coding:z
      # Existing products, read-only. PRODUCTS_DIR = absolute path of the folder
      # that holds the checkouts; unset = an empty volume.
      - ${PRODUCTS_DIR:-pf_products}:/home/runner/products:ro
      - pf_templates:/app/templates
      - pf_pipeline_runs:/app/data/pipelines/runs:ro
      - pf_figma_cache:/figma-cache:ro
    environment:
      - OPENSSL_armcap=0   # Apple-M4 fix: see Dockerfile.api note
      - ANTHROPIC_API_KEY=${ANTHROPIC_API_KEY:-}
      - SPRINT_RUNNER_PORT=8002
      - CLAUDE_CODE_MAX_OUTPUT_TOKENS=128000
      - PRODUCTS_DIR_HOST=${PRODUCTS_DIR:-}
      - PROJECTS_DIR_HOST=${PROJECTS_DIR:-}
      - *config-path
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "python3", "-c", "import urllib.request; urllib.request.urlopen('http://localhost:8002/health')"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 20s

  mcp-google-workspace:
    image: ${PF_REGISTRY:-ghcr.io/tichomir}/persona-forge-mcp-google-workspace:${PF_VERSION:-latest}
    ports:
      # one-time Google OAuth callback. Host port overridable (PF_MCP_OAUTH_PORT)
      # so a throwaway/second stack can avoid clashing with a running instance.
      - "127.0.0.1:${PF_MCP_OAUTH_PORT:-8000}:8000"
    volumes:
      - pf_config:/data/config
      - pf_mcp_tokens:/root/.google_workspace_mcp
    environment:
      - OPENSSL_armcap=0   # Apple-M4 fix: see Dockerfile.api note
      - HOST=0.0.0.0
      - WORKSPACE_MCP_HOST=0.0.0.0   # workspace-mcp >= 1.16 ignores HOST; see Dockerfile.mcp-workspace
      - FASTMCP_HTTP_ALLOWED_HOSTS=["mcp-google-workspace:8000","mcp-google-workspace"]
      - PORT=8000
      - *config-path
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "python3", "-c", "import urllib.request; urllib.request.urlopen('http://localhost:8000/health')"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 20s

  mcp-figma:
    image: ${PF_REGISTRY:-ghcr.io/tichomir}/persona-forge-mcp-figma:${PF_VERSION:-latest}
    volumes:
      - pf_config:/data/config:ro
      - pf_figma_cache:/figma-cache
    environment:
      - OPENSSL_armcap=0   # Apple-M4 fix: see Dockerfile.api note
      - PORT=8005
      - FRAMELINK_HOST=0.0.0.0
      - IMAGE_DIR=/figma-cache
      - *config-path
    restart: unless-stopped

  gui:
    image: ${PF_REGISTRY:-ghcr.io/tichomir}/persona-forge-gui:${PF_VERSION:-latest}
    ports:
      - "${PORT:-3000}:80"
    depends_on:
      - api
    restart: unless-stopped

# Docker-managed named volumes — created automatically on first `up`.
# Nothing on the host to pre-create. Inspect with `docker volume ls`.
volumes:
  pf_config:
  pf_personas:
  pf_skills:
  pf_builder:
  pf_knowledge:
  pf_pipeline_defs:
  pf_pipeline_runs:
  pf_roundtable_defs:
  pf_roundtable_runs:
  pf_team_defs:
  pf_team_runs:
  pf_survey_defs:
  pf_survey_runs:
  pf_interview_defs:
  pf_interview_runs:
  pf_scheduler:
  pf_multichat:
  pf_valuepacks:
  pf_templates:
  pf_persona_git:
  pf_projects:
  pf_products:
  pf_figma_cache:
  pf_mcp_tokens:
  pf_autopilot:
  pf_channels:
  pf_notifications:
COMPOSE_EOF

# 4. Pull + start
cd "$HOME_DIR"
say "Pulling images (first time may take a minute)…"
PF_REGISTRY="$REGISTRY" PF_VERSION="$VERSION" $COMPOSE -f docker-compose.release.yml pull
say "Starting PersonaForge…"
PF_REGISTRY="$REGISTRY" PF_VERSION="$VERSION" PORT="$PORT" $COMPOSE -f docker-compose.release.yml up -d --force-recreate

# 5. Install the `personaforge` lifecycle command (best-effort)
BIN_DIR="$HOME/.local/bin"
mkdir -p "$BIN_DIR"
# The CLI is embedded verbatim from install/personaforge — one source of
# truth, so a command added there actually reaches installed machines.
cat > "$BIN_DIR/personaforge.tmp" <<'PF_CLI_EOF'
#!/bin/sh
# ── personaforge — lifecycle wrapper for a release install ───────────────────
# Thin convenience around `compose -f docker-compose.release.yml` in the
# install dir (~/.personaforge).
#
# This file is the SINGLE SOURCE OF TRUTH for the CLI: the installer embeds it
# verbatim (scripts/gen_installer.py, marker __EMBEDDED_CLI__). It used to be
# duplicated as a cut-down heredoc inside install.sh, so commands added here
# never reached anyone's machine — `restart` sat unshipped for months.
set -eu

# The installer rewrites the placeholder with the real install dir; running
# this script straight from a clone falls back to the default location.
# NB: the guard below must NOT spell the placeholder in full, or the
# installer's substitution rewrites the detector too and the fallback fires
# on every install (caught by test_installed_cli_uses_the_install_dir).
PF_HOME_DEFAULT="__PF_HOME_DEFAULT__"
case "$PF_HOME_DEFAULT" in *PF_HOME_DEFAULT*) PF_HOME_DEFAULT="$HOME/.personaforge" ;; esac
HOME_DIR="${PERSONAFORGE_HOME:-$PF_HOME_DEFAULT}"

COMPOSE_FILE="docker-compose.release.yml"
PORT="${PORT:-3000}"
# Where `update` refreshes the compose file and this script from. Overridable
# for forks/testing; unset it (PF_SELF_UPDATE=0) to keep the current files.
PF_DEPLOY_RAW="${PF_DEPLOY_RAW:-https://raw.githubusercontent.com/tichomir/persona-forge-deploy/main}"
# How much history `logs` shows before following. `logs -f` alone replays
# everything since container start, which on a long-running install is a wall
# of text before the line you actually wanted.
TAIL="${PERSONAFORGE_LOG_TAIL:-100}"

# Which engine runs THIS install? The installer prefers Podman; this script used
# to take Docker whenever its command existed, even with Docker not running. The
# data sits in one engine's volumes, and `up` on the other one would start a
# second, empty PersonaForge. So: with both present, use the one that holds this
# install's data. PERSONAFORGE_ENGINE=podman|docker overrides.
have() { command -v "$1" >/dev/null 2>&1; }

pick_engine() {
    case "${PERSONAFORGE_ENGINE:-}" in
        podman|docker) echo "$PERSONAFORGE_ENGINE"; return 0 ;;
        "") ;;
        *) echo "PERSONAFORGE_ENGINE must be podman or docker." >&2; return 1 ;;
    esac
    if ! have podman && ! have docker; then
        echo "No container runtime found (podman/docker)." >&2; return 1
    fi
    have docker || { echo podman; return 0; }
    have podman || { echo docker; return 0; }

    # Compose names volumes <project>_<volume>; project = the folder's name.
    project="${COMPOSE_PROJECT_NAME:-$(basename "$HOME_DIR")}"
    project="$(printf '%s' "$project" | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9_-' | sed 's/^[_-]*//')"
    down=""
    for e in podman docker; do
        if vols="$("$e" volume ls -q 2>/dev/null)"; then
            if printf '%s\n' "$vols" | grep -qx "${project}_pf_config"; then
                echo "$e"; return 0
            fi
        else
            down="$down $e"
        fi
    done
    if [ -n "$down" ]; then
        echo "Could not find this install's data, and not running:$down." >&2
        echo "Start it and try again, or choose with PERSONAFORGE_ENGINE=podman (or docker)." >&2
        return 1
    fi
    echo podman   # nothing stored yet: same preference as the installer
}

pick_compose() {
    engine="$(pick_engine)" || return 1
    if [ "$engine" = podman ]; then
        if have podman-compose; then echo "podman-compose"
        elif podman compose version >/dev/null 2>&1; then echo "podman compose"
        else echo "Podman needs podman-compose:  pip3 install podman-compose" >&2; return 1
        fi
    elif docker compose version >/dev/null 2>&1; then echo "docker compose"
    else echo "docker-compose"
    fi
}

[ -f "$HOME_DIR/$COMPOSE_FILE" ] || { echo "Not installed: $HOME_DIR/$COMPOSE_FILE missing. Run the installer first." >&2; exit 1; }

COMPOSE=""
case "${1:-}" in
    start|up|stop|down|restart|recreate|update|logs|status|ps|uninstall)
        COMPOSE="$(pick_compose)" || exit 1 ;;
esac

run() { ( cd "$HOME_DIR" && $COMPOSE -f "$COMPOSE_FILE" "$@" ); }

case "${1:-}" in
    start|up)     run up -d ;;
    stop|down)    run down ;;
    # Bounce the containers in place — seconds, and keeps them. If the stack
    # isn't up (nothing to restart), fall back to bringing it up.
    restart)      shift; run restart "$@" || run up -d ;;
    # Full teardown + recreate. Needed when the compose file itself changed
    # (new services, new volume mounts) — a plain restart won't pick those up.
    recreate)     run down && run up -d ;;
    update)
        # `update` used to be just `pull && up -d` — new IMAGES against the
        # compose the installer wrote, possibly months ago. So a release that
        # added a named volume never applied, and the data that volume existed
        # to protect was thrown away on every upgrade: orchestrator settings
        # and standing instructions reset to defaults, every time. Refresh the
        # topology (and this script) first, then upgrade.
        if [ "${PF_SELF_UPDATE:-1}" != "0" ]; then
            fetch() {  # $1 = remote name, $2 = destination
                if command -v curl >/dev/null 2>&1; then
                    curl -fsSL "$PF_DEPLOY_RAW/$1" -o "$2" 2>/dev/null
                elif command -v wget >/dev/null 2>&1; then
                    wget -qO "$2" "$PF_DEPLOY_RAW/$1" 2>/dev/null
                else
                    return 1
                fi
            }
            tmp="$(mktemp)" || tmp=""
            if [ -n "$tmp" ] && fetch "$COMPOSE_FILE" "$tmp" && [ -s "$tmp" ]; then
                if ! cmp -s "$tmp" "$HOME_DIR/$COMPOSE_FILE"; then
                    backup="$HOME_DIR/$COMPOSE_FILE.bak-$(date +%Y%m%d%H%M%S)"
                    cp "$HOME_DIR/$COMPOSE_FILE" "$backup" 2>/dev/null || true
                    cp "$tmp" "$HOME_DIR/$COMPOSE_FILE"
                    echo "▸ Updated the compose file (previous saved as $(basename "$backup"))."
                fi
            else
                echo "▸ Could not fetch the latest compose file — continuing with the current one." >&2
            fi
            [ -n "$tmp" ] && rm -f "$tmp"

            # Refresh this script too, so new commands arrive with an update
            # instead of requiring the installer to be re-run. Written via a
            # temp file + mv: replacing a running sh script in place is not
            # safe, but a rename leaves this process on its old inode.
            self="$0"
            tmp2="$(mktemp)" || tmp2=""
            if [ -n "$tmp2" ] && fetch personaforge "$tmp2" && [ -s "$tmp2" ]; then
                # Assemble the placeholder at runtime. Spelled literally, the
                # INSTALLER's own global substitution rewrites this line too —
                # the sed then reads s|/your/dir|/your/dir|g, the freshly
                # fetched script keeps its placeholder, and the refreshed CLI
                # falls back to ~/.personaforge. (Third variant of that trap;
                # pinned by test_self_update_substitutes_the_install_dir.)
                ph="__PF_HOME""_DEFAULT__"
                sed "s|$ph|$HOME_DIR|g" "$tmp2" > "$tmp2.done" 2>/dev/null || cp "$tmp2" "$tmp2.done"
                if ! cmp -s "$tmp2.done" "$self"; then
                    chmod +x "$tmp2.done" 2>/dev/null || true
                    if mv "$tmp2.done" "$self" 2>/dev/null; then
                        echo "▸ Updated the personaforge command itself."
                    fi
                fi
                rm -f "$tmp2" "$tmp2.done" 2>/dev/null || true
            fi
        fi
        # --force-recreate: podman-compose replaces a container only when its
        # SETTINGS changed, not when a newer image was pulled. Without it, an
        # update to a release with the same compose file kept the old version
        # running and said nothing. Data is in named volumes and stays.
        run pull && run up -d --force-recreate ;;
    logs)
        shift
        n="$TAIL"
        # `personaforge logs -n 500 api` / `--tail 500` / `--tail=all`
        case "${1:-}" in
            -n|--tail) n="${2:-$TAIL}"; shift 2 ;;
            --tail=*)  n="${1#--tail=}"; shift ;;
        esac
        run logs -f --tail "$n" "$@" ;;
    status|ps)    run ps ;;
    open)         ( open "http://localhost:$PORT" 2>/dev/null || xdg-open "http://localhost:$PORT" 2>/dev/null || echo "http://localhost:$PORT" ) ;;
    uninstall)
        printf "Stop containers and remove %s? Your data/ is kept. [y/N] " "$HOME_DIR"
        read -r ans
        case "$ans" in
            y|Y) run down; rm -f "$HOME_DIR/$COMPOSE_FILE"; echo "Removed. Data preserved in $HOME_DIR/data." ;;
            *)   echo "Cancelled." ;;
        esac ;;
    ""|help|-h|--help)
        cat <<EOF
personaforge — manage your PersonaForge install

  personaforge start          Start the stack (detached)
  personaforge stop           Stop the stack
  personaforge restart [svc]  Bounce the stack (or one service) in place
  personaforge recreate       Tear down and recreate (after a compose change)
  personaforge update         Refresh the compose + this command, pull images,
                              replace the running version (keeps your data)
  personaforge logs [svc]     Follow logs, last $TAIL lines first
                              (-n 500 / --tail=all for more history)
  personaforge status         Show container status
  personaforge open           Open the GUI in your browser
  personaforge uninstall      Stop + remove the compose file (keeps data/)

Install dir: $HOME_DIR   (override with PERSONAFORGE_HOME)
Podman or Docker is found automatically (override with PERSONAFORGE_ENGINE)
EOF
        ;;
    *) echo "Unknown command: $1 (try 'personaforge help')" >&2; exit 1 ;;
esac
PF_CLI_EOF
sed "s|__PF_HOME_DEFAULT__|$HOME_DIR|g" "$BIN_DIR/personaforge.tmp" > "$BIN_DIR/personaforge"
rm -f "$BIN_DIR/personaforge.tmp"
chmod +x "$BIN_DIR/personaforge" 2>/dev/null || true

# Make sure ~/.local/bin is on PATH so `personaforge` works without a full path.
# If it isn't, add it to the user's shell rc (idempotent) so new shells pick it
# up, and below we tell them how to activate it in the current shell too.
PF_RC=""
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;  # already on PATH — nothing to do
  *)
    case "${SHELL:-}" in
      *zsh)  PF_RC="$HOME/.zshrc" ;;
      *bash) PF_RC="$HOME/.bashrc" ;;
      *)     PF_RC="$HOME/.profile" ;;
    esac
    PF_PATH_LINE='export PATH="$HOME/.local/bin:$PATH"'
    if ! grep -qsF "$PF_PATH_LINE" "$PF_RC" 2>/dev/null; then
      printf '\n# Added by the PersonaForge installer\n%s\n' "$PF_PATH_LINE" >> "$PF_RC" 2>/dev/null || true
    fi
    ;;
esac

say "PersonaForge is starting at http://localhost:$PORT"
say "Connect Claude in Settings -> Anthropic (either works):"
say "  - Claude Code seat (no API key): run 'claude setup-token' where you're signed in, paste it under Claude access"
say "  - or paste an Anthropic API key"
say "Manage it anytime with:  personaforge start | stop | restart | update | logs | status"
if [ -n "$PF_RC" ]; then
  say "Note: ~/.local/bin wasn't on your PATH — added it to $PF_RC."
  say "  Open a NEW terminal, or run now:  export PATH=\"\$HOME/.local/bin:\$PATH\""
  say "  Until then, use the full path:    $BIN_DIR/personaforge status"
fi
( command -v open >/dev/null 2>&1 && open "http://localhost:$PORT" ) \
    || ( command -v xdg-open >/dev/null 2>&1 && xdg-open "http://localhost:$PORT" ) || true
