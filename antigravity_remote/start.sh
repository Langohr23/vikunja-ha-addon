#!/bin/bash
set -euo pipefail

# Scrub Supervisor tokens defensively
unset SUPERVISOR_TOKEN HASSIO_TOKEN

# Keep standard Debian sbin directories available for root startup tasks (groupmod/usermod/etc.)
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

echo "Starting Antigravity Remote Add-on..."

OPTIONS_FILE="/data/options.json"
HOME_DIR="/data/home"
DEFAULT_WORKSPACE_DIR="/data/workspace"
PERSIST_DIR="${HOME_DIR}/.gemini"
CONFIG_DIR="${PERSIST_DIR}/config"
CLI_DIR="${PERSIST_DIR}/antigravity-cli"
MCP_CONFIG_FILE="${CONFIG_DIR}/mcp_config.json"

# Defaults
INSTANCE_NAME="Home Assistant"
API_KEY=""
WORKSPACE_DIR="$DEFAULT_WORKSPACE_DIR"
PUID=1000
PGID=1000
MCP_CONFIG_RAW=""
ENABLE_WEB_TERMINAL="true"
RUNTIME_ENV_ARGS=()

if [ -f "$OPTIONS_FILE" ]; then
    INSTANCE_NAME=$(jq -r '.instance_name // "Home Assistant"' "$OPTIONS_FILE")
    API_KEY=$(jq -r '.api_key // empty' "$OPTIONS_FILE")
    WORKSPACE_DIR=$(jq -r 'if (.workspace_dir // "") == "" then "/data/workspace" else .workspace_dir end' "$OPTIONS_FILE")
    PUID=$(jq -r 'if .puid == null then 1000 else .puid end' "$OPTIONS_FILE")
    PGID=$(jq -r 'if .pgid == null then 1000 else .pgid end' "$OPTIONS_FILE")
    MCP_CONFIG_RAW=$(jq -r '.mcp_config_json // empty' "$OPTIONS_FILE")
    ENABLE_WEB_TERMINAL=$(jq -r 'if .enable_web_terminal == false then "false" else "true" end' "$OPTIONS_FILE")

    # Collect custom environment variables without exporting them into the root startup shell
    ENV_COUNT=$(jq -r '.env_vars // [] | length' "$OPTIONS_FILE" 2>/dev/null || echo 0)
    if [ "$ENV_COUNT" -gt 0 ]; then
        echo "Collecting $ENV_COUNT custom environment variable(s) from options..."
        for ((i=0; i<ENV_COUNT; i++)); do
            VAR_NAME=$(jq -r ".env_vars[$i].name // empty" "$OPTIONS_FILE")
            VAR_VALUE=$(jq -r ".env_vars[$i].value // \"\"" "$OPTIONS_FILE")
            if [ -n "$VAR_NAME" ]; then
                if [[ "$VAR_NAME" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
                    RUNTIME_ENV_ARGS+=("${VAR_NAME}=${VAR_VALUE}")
                    echo "Custom env queued for runtime: $VAR_NAME"
                else
                    echo "Warning: ignoring invalid env_vars name '${VAR_NAME}'." >&2
                fi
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

# Verify trusted /data/home is not a symlink before any account or filesystem setup
if [ -L "$HOME_DIR" ]; then
    echo "Error: ${HOME_DIR} must not be a symlink." >&2
    exit 1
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

# Build command prefixes for dropping privileges:
# - CLEAN_RUN_PREFIX: minimal environment for internal setup checks (unaffected by user env_vars)
# - RUNTIME_PREFIX: runtime environment for agy and ttyd (with api_key and user env_vars)
CLEAN_RUN_PREFIX=(
    env -i
    "HOME=${HOME_DIR}"
    "USER=${RUN_USER}"
    "LOGNAME=${RUN_USER}"
    "PATH=/usr/local/bin:/usr/bin:/bin"
)

RUNTIME_PREFIX=(
    env
    "USER=${RUN_USER}"
    "LOGNAME=${RUN_USER}"
    "PATH=/usr/local/bin:/usr/bin:/bin"
    "AGY_CLI_DISABLE_AUTO_UPDATE=true"
)
if [ -n "$API_KEY" ]; then
    RUNTIME_PREFIX+=("GEMINI_API_KEY=${API_KEY}")
    echo "GEMINI_API_KEY configured from add-on options."
fi
if [ "${#RUNTIME_ENV_ARGS[@]}" -gt 0 ]; then
    RUNTIME_PREFIX+=("${RUNTIME_ENV_ARGS[@]}")
fi
# Keep HOME pinned to HOME_DIR after env_vars so agy/ttyd always use the migrated credentials and MCP config
RUNTIME_PREFIX+=("HOME=${HOME_DIR}")

if [ "$PUID" -ne 0 ] || [ "$PGID" -ne 0 ]; then
    CLEAN_RUN_PREFIX=(setpriv --reuid="$PUID" --regid="$PGID" --clear-groups -- "${CLEAN_RUN_PREFIX[@]}")
    RUNTIME_PREFIX=(setpriv --reuid="$PUID" --regid="$PGID" --clear-groups -- "${RUNTIME_PREFIX[@]}")
fi

# Prepare trusted /data/home without following symlinks and migrate legacy /data/.gemini
mkdir -p "$HOME_DIR"
if [ -d /data/.gemini ] && [ ! -L /data/.gemini ]; then
    if [ ! -e "$PERSIST_DIR" ] && [ ! -L "$PERSIST_DIR" ]; then
        echo "Migrating existing /data/.gemini to ${PERSIST_DIR}..."
        mv /data/.gemini "$PERSIST_DIR"
    else
        echo "Warning: both /data/.gemini and ${PERSIST_DIR} exist; skipping automatic migration." >&2
    fi
fi
chown -hRP "${PUID}:${PGID}" "$HOME_DIR"
chmod 700 "$HOME_DIR"

# Build mcp_config.json in a private root-owned temp dir, then install it as the runtime user
TMP_DIR=$(mktemp -d)
TMP_MCP="${TMP_DIR}/mcp_config.json"
cleanup_tmp_dir() {
    rm -rf "${TMP_DIR:-}"
}
trap cleanup_tmp_dir EXIT

if [ -n "$MCP_CONFIG_RAW" ]; then
    if echo "$MCP_CONFIG_RAW" | jq -e '.mcpServers' >/dev/null 2>&1; then
        echo "$MCP_CONFIG_RAW" | jq '.' > "$TMP_MCP"
    else
        echo "Error: mcp_config_json must be valid JSON containing a top-level \"mcpServers\" object." >&2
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

CONFIGURED_SERVERS=$(jq -r '.mcpServers | keys | join(", ")' "$TMP_MCP")

# Write MCP config and set directory/file permissions as the runtime user (avoids root symlink traversal)
"${CLEAN_RUN_PREFIX[@]}" bash -c '
    set -euo pipefail
    umask 077
    persist_dir="$1"
    config_dir="$2"
    cli_dir="$3"
    mcp_file="$4"

    if [ -L "$persist_dir" ] || [ -L "$config_dir" ] || [ -L "$cli_dir" ]; then
        echo "Error: Antigravity config directories inside /data/home must not be symlinks." >&2
        exit 1
    fi

    mkdir -p "$config_dir" "$cli_dir"
    chmod 700 "$persist_dir" "$config_dir"

    tmp_file="$(mktemp "${config_dir}/mcp_config.json.XXXXXX")"
    cleanup_tmp() { rm -f "${tmp_file:-}"; }
    trap cleanup_tmp EXIT
    cat > "$tmp_file"
    chmod 600 "$tmp_file"
    mv -fT "$tmp_file" "$mcp_file"
    trap - EXIT
' _ "$PERSIST_DIR" "$CONFIG_DIR" "$CLI_DIR" "$MCP_CONFIG_FILE" < "$TMP_MCP"

cleanup_tmp_dir
trap - EXIT

echo "Configured MCP servers: ${CONFIGURED_SERVERS:-none}"
echo "Runtime identity: ${RUN_USER} (UID=${PUID}, GID=${PGID}), HOME=${HOME_DIR}"

# Only take ownership of the dedicated /data/workspace directory; never recursively chown arbitrary paths
LOGICAL_WORKSPACE=$(realpath -sm -- "$WORKSPACE_DIR")
if [ "$LOGICAL_WORKSPACE" = "$DEFAULT_WORKSPACE_DIR" ] || [[ "$LOGICAL_WORKSPACE" == "${DEFAULT_WORKSPACE_DIR}/"* ]]; then
    if [ -L "$DEFAULT_WORKSPACE_DIR" ]; then
        echo "Error: ${DEFAULT_WORKSPACE_DIR} must not be a symlink." >&2
        exit 1
    fi
    RESOLVED_WORKSPACE=$(realpath -m -- "$WORKSPACE_DIR")
    if [ "$RESOLVED_WORKSPACE" != "$DEFAULT_WORKSPACE_DIR" ] && [[ "$RESOLVED_WORKSPACE" != "${DEFAULT_WORKSPACE_DIR}/"* ]]; then
        echo "Error: workspace_dir '${WORKSPACE_DIR}' resolves outside '${DEFAULT_WORKSPACE_DIR}'." >&2
        exit 1
    fi
    mkdir -p "$DEFAULT_WORKSPACE_DIR"
    chown -hRP "${PUID}:${PGID}" "$DEFAULT_WORKSPACE_DIR"
    if [ "$RESOLVED_WORKSPACE" != "$DEFAULT_WORKSPACE_DIR" ]; then
        "${CLEAN_RUN_PREFIX[@]}" mkdir -p "$RESOLVED_WORKSPACE"
    fi
    WORKSPACE_DIR="$RESOLVED_WORKSPACE"
else
    if [ ! -e "$WORKSPACE_DIR" ]; then
        "${CLEAN_RUN_PREFIX[@]}" mkdir -p "$WORKSPACE_DIR" 2>/dev/null || true
    fi
    if ! "${CLEAN_RUN_PREFIX[@]}" test -d "$WORKSPACE_DIR" || \
       ! "${CLEAN_RUN_PREFIX[@]}" test -r "$WORKSPACE_DIR" || \
       ! "${CLEAN_RUN_PREFIX[@]}" test -x "$WORKSPACE_DIR"; then
        echo "Error: workspace_dir '${WORKSPACE_DIR}' does not exist or is not accessible by UID=${PUID}, GID=${PGID}." >&2
        echo "Use '${DEFAULT_WORKSPACE_DIR}' (default) or adjust workspace_dir / puid / pgid." >&2
        exit 1
    fi
    if ! "${CLEAN_RUN_PREFIX[@]}" test -w "$WORKSPACE_DIR"; then
        echo "Warning: workspace_dir '${WORKSPACE_DIR}' is not writable by UID=${PUID}, GID=${PGID}." >&2
    fi
fi

cd "$WORKSPACE_DIR"
echo "Workspace directory: $(pwd)"

TTYD_PID=""
if [ "$ENABLE_WEB_TERMINAL" = "true" ]; then
    echo "Starting Ingress Web Terminal on port 8099..."
    "${RUNTIME_PREFIX[@]}" /usr/local/bin/ttyd -W -p 8099 /app/web-terminal.sh &
    TTYD_PID=$!
else
    echo "Ingress Web Terminal disabled (enable_web_terminal: false)."
fi

cleanup() {
    echo "Stopping Antigravity Remote Control and Web Terminal..."
    "${RUNTIME_PREFIX[@]}" /usr/local/bin/agy remote-control stop >/dev/null 2>&1 || true
    if [ -n "$TTYD_PID" ]; then
        kill "$TTYD_PID" >/dev/null 2>&1 || true
        wait "$TTYD_PID" >/dev/null 2>&1 || true
    fi
    exit 0
}
trap cleanup SIGTERM SIGINT

# Start and monitor Remote Control without crash-looping if login is still pending
NOTIFIED_LOGIN=0
while true; do
    STATUS_OUT=$("${RUNTIME_PREFIX[@]}" /usr/local/bin/agy remote-control status 2>&1 || true)
    if grep -qiE "Daemon status:\s*(active|running)" <<< "$STATUS_OUT"; then
        NOTIFIED_LOGIN=0
        sleep 30 &
        wait $!
    else
        echo "Starting Antigravity Remote Control (instance: $INSTANCE_NAME)..."
        if "${RUNTIME_PREFIX[@]}" /usr/local/bin/agy remote-control start --name "$INSTANCE_NAME"; then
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
