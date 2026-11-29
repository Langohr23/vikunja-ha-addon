#!/bin/bash

if [ -f /data/options.json ]; then
    OUTLOOK_CLIENT_ID=$(jq -r '.outlook_client_id // empty' /data/options.json)
    if [ -n "$OUTLOOK_CLIENT_ID" ]; then
        export OUTLOOK_CLIENT_ID
    fi
fi

echo "============================================================"
echo "  Outlook.com MCP Server - Home Assistant Web Terminal"
echo "============================================================"
echo ""
echo "MCP Endpoint: http://<host>:8080/mcp"
echo ""
echo "To sign in with your Outlook.com account, run:"
echo "  outlook-mcp auth"
echo "============================================================"
echo ""

exec /bin/bash -l
