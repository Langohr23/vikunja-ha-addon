#!/bin/bash
set -e

echo "Starting Outlook.com MCP Server Add-on..."

OPTIONS_FILE="/data/options.json"
PERSIST_SHARE="/data/local_share"
PERSIST_CONFIG="/data/config"
PERSIST_CACHE="/data/cache"
PERSIST_OUTLOOK="/data/outlook-mcp"

mkdir -p "$PERSIST_SHARE" "$PERSIST_CONFIG" "$PERSIST_CACHE" "$PERSIST_OUTLOOK" /root/.local

# Persist token/cache/config directories across container restarts
for target_pair in \
    "/root/.local/share:$PERSIST_SHARE" \
    "/root/.config:$PERSIST_CONFIG" \
    "/root/.cache:$PERSIST_CACHE" \
    "/root/.outlook-mcp:$PERSIST_OUTLOOK"
do
    SRC="${target_pair%%:*}"
    DST="${target_pair##*:}"
    if [ -d "$SRC" ] && [ ! -L "$SRC" ]; then
        cp -r "$SRC/." "$DST/" 2>/dev/null || true
        rm -rf "$SRC"
    fi
    ln -sfn "$DST" "$SRC"
done

OUTLOOK_CLIENT_ID=""
OUTLOOK_TENANT_ID="consumers"
ENABLE_WEB_TERMINAL="true"
if [ -f "$OPTIONS_FILE" ]; then
    OUTLOOK_CLIENT_ID=$(jq -r '.outlook_client_id // empty' "$OPTIONS_FILE")
    OUTLOOK_TENANT_ID=$(jq -r '.outlook_tenant_id // "consumers"' "$OPTIONS_FILE")
    ENABLE_WEB_TERMINAL=$(jq -r 'if .enable_web_terminal == false then "false" else "true" end' "$OPTIONS_FILE")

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

if [ -n "$OUTLOOK_CLIENT_ID" ]; then
    export OUTLOOK_CLIENT_ID
    export OUTLOOK_TENANT_ID
    export OUTLOOK_MCP_CLIENT_ID="$OUTLOOK_CLIENT_ID"
    export OUTLOOK_MCP_TENANT_ID="$OUTLOOK_TENANT_ID"
    export MSGRAPH_MCP_CLIENT_ID="$OUTLOOK_CLIENT_ID"
    export MSGRAPH_MCP_TENANT_ID="$OUTLOOK_TENANT_ID"

    OUTLOOK_CFG="${PERSIST_OUTLOOK}/config.json"
    if [ -f "$OUTLOOK_CFG" ]; then
        jq --arg cid "$OUTLOOK_CLIENT_ID" '.client_id = $cid' "$OUTLOOK_CFG" > "${OUTLOOK_CFG}.tmp" && mv "${OUTLOOK_CFG}.tmp" "$OUTLOOK_CFG"
    else
        jq -n --arg cid "$OUTLOOK_CLIENT_ID" '{client_id: $cid}' > "$OUTLOOK_CFG"
    fi
    chmod 600 "$OUTLOOK_CFG"
    echo "Outlook Client ID configured in $OUTLOOK_CFG."
elif [ -z "${OUTLOOK_CLIENT_ID:-}" ]; then
    echo "Warning: outlook_client_id is not set in add-on options!"
fi

TTYD_PID=""
if [ "$ENABLE_WEB_TERMINAL" = "true" ]; then
    echo "Starting Ingress Web Terminal on port 8099..."
    ttyd -W -p 8099 /app/web-terminal.sh &
    TTYD_PID=$!
else
    echo "Ingress Web Terminal disabled (enable_web_terminal: false)."
fi

cleanup() {
    echo "Stopping Outlook.com MCP Server..."
    if [ -n "$TTYD_PID" ]; then
        kill "$TTYD_PID" >/dev/null 2>&1 || true
    fi
    exit 0
}
trap cleanup SIGTERM SIGINT

OUTLOOK_BIN=$(command -v outlook-mcp || command -v outlook-graph-mcp || true)
if [ -z "$OUTLOOK_BIN" ]; then
    echo "Error: Neither outlook-mcp nor outlook-graph-mcp binary found!"
    exit 1
fi

echo "Starting mcp-proxy (Streamable HTTP/SSE) on port 8080 using $OUTLOOK_BIN..."
exec mcp-proxy --port=8080 --host=0.0.0.0 --pass-environment -- "$OUTLOOK_BIN"
