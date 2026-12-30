#!/bin/bash
set -euo pipefail

# Scrub Supervisor tokens defensively
unset SUPERVISOR_TOKEN HASSIO_TOKEN

echo "Starting Antigravity Remote Add-on..."

OPTIONS_FILE="/data/options.json"
HOME_DIR="/data/home"
PERSIST_DIR="${HOME_DIR}/.gemini"
CONFIG_DIR="${PERSIST_DIR}/config"
CLI_DIR="${PERSIST_DIR}/antigravity-cli"
MCP_CONFIG_FILE="${CONFIG_DIR}/mcp_config.json"

# Migrate legacy /data/.gemini from pre-1.1.0 installs into non-symlinked /data/home/.gemini
mkdir -p "$HOME_DIR"
if [ -d /data/.gemini ] && [ ! -L /data/.gemini ]; then
    if [ ! -e "$PERSIST_DIR" ]; then
        echo "Migrating existing /data/.gemini to ${PERSIST_DIR}..."
        mv /data/.gemini "$PERSIST_DIR"
    else
        cp -Rn /data/.gemini/. "$PERSIST_DIR/" 2>/dev/null || true
    fi
fi
mkdir -p "$CONFIG_DIR" "$CLI_DIR"

# Defaults
INSTANCE_NAME="Home Assistant"
API_KEY=""
WORKSPACE_DIR="/data/workspace"
PUID=1000
PGID=1000
MCP_CONFIG_RAW=""
ENABLE_WEB_TERMINAL="true"

# Keep root-owned /usr/local/bin/agy immutable by default (can be overridden via env_vars)
export PATH="/usr/local/bin:/usr/bin:/bin"
export AGY_CLI_DISABLE_AUTO_UPDATE="true"

if [ -f "$OPTIONS_FILE" ]; then
    INSTANCE_NAME=$(jq -r '.instance_name // "Home Assistant"' "$OPTIONS_FILE")
    API_KEY=$(jq -r '.api_key // empty' "$OPTIONS_FILE")
    WORKSPACE_DIR=$(jq -r '.workspace_dir // "/data/workspace"' "$OPTIONS_FILE")
    PUID=$(jq -r 'if .puid == null then 1000 else .puid end' "$OPTIONS_FILE")
    PGID=$(jq -r 'if .pgid == null then 1000 else .pgid end' "$OPTIONS_FILE")
    MCP_CONFIG_RAW=$(jq -r '.mcp_config_json // empty' "$OPTIONS_FILE")
    ENABLE_WEB_TERMINAL=$(jq -r 'if .enable_web_terminal == false then "false" else "true" end' "$OPTIONS_FILE")

    # Apply custom environment variables
    ENV_COUNT=$(jq -r '.env_vars // [] | length' "$OPTIONS_FILE" 2>/dev/null || echo 0)
    if [ "$ENV_COUNT" -gt 0 ]; then
        echo "Applying $ENV_COUNT custom environment variable(s) from options..."
        for ((i=0; i<ENV_COUNT; i++)); do
            VAR_NAME=$(jq -r ".env_vars[$i].name // empty" "$OPTIONS_FILE")
            VAR_VALUE=$(jq -r ".env_vars[$i].value // \"\"" "$OPTIONS_FILE")
            if [ -n "$VAR_NAME" ]; then
                export "${VAR_NAME}=${VAR_VALUE}"
                echo "Custom env set: $VAR_NAME"
            fi
        done
    fi
fi

if ! [[ "$PUID" =~ ^[0-9]+$ ]] || [ "$PUID" -gt 65534 ]; then
    echo "Error: puid must be an integer between 0 and 65534 (got: $PUID)." >&2
    exit 1
fi
if ! [[ "$PGID" =~ ^[0-9]+$ ]] || [ "$PGID" -gt 65534 ]; then
    echo "Error: pgid must be an integer between 0 and 65534 (got: $PGID)." >&2
    exit 1
fi

if [ -n "$API_KEY" ]; then
    export GEMINI_API_KEY="$API_KEY"
    echo "GEMINI_API_KEY configured from add-on options."
fi

# Configure runtime user/group for PUID/PGID
if [ "$PUID" -ne 0 ] || [ "$PGID" -ne 0 ]; then
    if ! getent group "$PGID" >/dev/null 2>&1; then
        if getent group agy >/dev/null 2>&1; then
            groupmod -g "$PGID" agy
        else
            groupadd --gid "$PGID" agy
        fi
    fi

    EXISTING_USER="$(getent passwd "$PUID" | cut -d: -f1 || true)"
    if [ -n "$EXISTING_USER" ]; then
        RUN_USER="$EXISTING_USER"
        if [ "$PUID" -ne 0 ]; then
            usermod -g "$PGID" -d "$HOME_DIR" "$RUN_USER" 2>/dev/null || true
        fi
    else
        if getent passwd agy >/dev/null 2>&1; then
            usermod -u "$PUID" -g "$PGID" -d "$HOME_DIR" agy
        else
            useradd --uid "$PUID" --gid "$PGID" --home-dir "$HOME_DIR" --no-create-home --shell /bin/bash agy
        fi
        RUN_USER="agy"
    fi
else
    RUN_USER="root"
fi

export HOME="$HOME_DIR"
export USER="$RUN_USER"
export LOGNAME="$RUN_USER"

# Build mcp_config.json
TMP_MCP=$(mktemp)
if [ -n "$MCP_CONFIG_RAW" ]; then
    if echo "$MCP_CONFIG_RAW" | jq -e '.mcpServers' >/dev/null 2>&1; then
        echo "$MCP_CONFIG_RAW" | jq '.' > "$TMP_MCP"
    else
        echo "Error: mcp_config_json must be valid JSON containing a top-level \"mcpServers\" object."
        rm -f "$TMP_MCP"
        exit 1
    fi
else
    echo '{"mcpServers": {}}' > "$TMP_MCP"
fi

if [ -f "$OPTIONS_FILE" ]; then
    SERVER_COUNT=$(jq -r '.mcp_servers // [] | length' "$OPTIONS_FILE" 2>/dev/null || echo 0)
    for ((i=0; i<SERVER_COUNT; i++)); do
        S_NAME=$(jq -r ".mcp_servers[$i].name // empty" "$OPTIONS_FILE")
        S_URL=$(jq -r ".mcp_servers[$i].server_url // empty" "$OPTIONS_FILE")
        S_AUTH=$(jq -r ".mcp_servers[$i].auth_header // empty" "$OPTIONS_FILE")
        S_CMD=$(jq -r ".mcp_servers[$i].command // empty" "$OPTIONS_FILE")
        S_ARGS=$(jq -r ".mcp_servers[$i].args // empty" "$OPTIONS_FILE")

        if [ -z "$S_NAME" ]; then
            continue
        fi

        if [ -n "$S_URL" ]; then
            if [ -n "$S_AUTH" ]; then
                jq --arg name "$S_NAME" --arg url "$S_URL" --arg auth "$S_AUTH" \
                    '.mcpServers[$name] = {"serverUrl": $url, "headers": {"Authorization": $auth}}' \
                    "$TMP_MCP" > "${TMP_MCP}.next" && mv "${TMP_MCP}.next" "$TMP_MCP"
            else
                jq --arg name "$S_NAME" --arg url "$S_URL" \
                    '.mcpServers[$name] = {"serverUrl": $url}' \
                    "$TMP_MCP" > "${TMP_MCP}.next" && mv "${TMP_MCP}.next" "$TMP_MCP"
            fi
        elif [ -n "$S_CMD" ]; then
            jq --arg name "$S_NAME" --arg cmd "$S_CMD" --arg args "$S_ARGS" \
                '.mcpServers[$name] = {"command": $cmd, "args": ($args | split(" ") | map(select(length > 0)))}' \
                "$TMP_MCP" > "${TMP_MCP}.next" && mv "${TMP_MCP}.next" "$TMP_MCP"
        else
            echo "Warning: MCP server '$S_NAME' has neither server_url nor command; skipping."
        fi
    done
fi

mv "$TMP_MCP" "$MCP_CONFIG_FILE"
mkdir -p "$WORKSPACE_DIR"

chown -R "${PUID}:${PGID}" "$HOME_DIR" "$WORKSPACE_DIR"
chmod 700 "$HOME_DIR" "$PERSIST_DIR" "$CONFIG_DIR"
chmod 600 "$MCP_CONFIG_FILE"

CONFIGURED_SERVERS=$(jq -r '.mcpServers | keys | join(", ")' "$MCP_CONFIG_FILE")
echo "Configured MCP servers: ${CONFIGURED_SERVERS:-none}"
echo "Runtime identity: ${RUN_USER} (UID=${PUID}, GID=${PGID}), HOME=${HOME}"

cd "$WORKSPACE_DIR"
echo "Workspace directory: $(pwd)"

run_as_user() {
    if [ "$PUID" -eq 0 ] && [ "$PGID" -eq 0 ]; then
        "$@"
    else
        setpriv --reuid="$PUID" --regid="$PGID" --clear-groups -- "$@"
    fi
}

TTYD_PID=""
if [ "$ENABLE_WEB_TERMINAL" = "true" ]; then
    echo "Starting Ingress Web Terminal on port 8099..."
    run_as_user ttyd -W -p 8099 /app/web-terminal.sh &
    TTYD_PID=$!
else
    echo "Ingress Web Terminal disabled (enable_web_terminal: false)."
fi

cleanup() {
    echo "Stopping Antigravity Remote Control and Web Terminal..."
    run_as_user agy remote-control stop >/dev/null 2>&1 || true
    if [ -n "$TTYD_PID" ]; then
        kill "$TTYD_PID" >/dev/null 2>&1 || true
    fi
    exit 0
}
trap cleanup SIGTERM SIGINT

# Start and monitor Remote Control without crash-looping if login is still pending
NOTIFIED_LOGIN=0
while true; do
    STATUS_OUT=$(run_as_user agy remote-control status 2>&1 || true)
    if grep -qiE "Daemon status:\s*(active|running)" <<< "$STATUS_OUT"; then
        NOTIFIED_LOGIN=0
        sleep 30 &
        wait $!
    else
        echo "Starting Antigravity Remote Control (instance: $INSTANCE_NAME)..."
        if run_as_user agy remote-control start --name "$INSTANCE_NAME"; then
            echo "Antigravity Remote Control is running."
            NOTIFIED_LOGIN=0
            sleep 30 &
            wait $!
        else
            if [ "$NOTIFIED_LOGIN" -eq 0 ]; then
                echo "Remote Control could not start yet (most likely waiting for Google login)."
                echo "Open the Add-on Web UI in Home Assistant and run: agy"
                NOTIFIED_LOGIN=1
            fi
            sleep 15 &
            wait $!
        fi
    fi
done
