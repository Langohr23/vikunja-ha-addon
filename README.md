# Home Assistant Add-ons Repository

> [!NOTE]
> **Unofficial Community Add-ons.** This repository is not affiliated with, endorsed by, or sponsored by Vikunja, Joplin, or Google (Antigravity). All third-party images and tools are downloaded directly from their official upstream sources during the local Docker build on your Home Assistant instance.

This repository contains multiple [Home Assistant](https://www.home-assistant.io/) Add-ons.

## Available Add-ons

### 1. Vikunja All-in-One
A self-hosted to-do app. Runs Vikunja (API + Frontend) with an SQLite database in a single container.
[Learn more about Vikunja installation](#vikunja-installation)

### 2. Joplin Server All-in-One
A self-hosted synchronization server for [Joplin](https://joplinapp.org/), the open-source note-taking app. Includes an integrated PostgreSQL database.

### 3. Antigravity Remote
Runs Google Antigravity CLI (`agy`) with Remote Control in Home Assistant so you can access local-network MCP servers via Gemini Remote (`antigravity.google`).

### 4. Outlook.com MCP Server
Exposes [`mpalermiti/outlook-mcp`](https://github.com/mpalermiti/outlook-mcp) over Streamable HTTP (port `8080`) for personal Outlook.com accounts (mail, calendar, contacts, tasks).

### 5. IMAP/SMTP Email MCP Server
Exposes [`codefuturist/email-mcp`](https://github.com/codefuturist/email-mcp) over Streamable HTTP (port `8081`) for multi-account IMAP/SMTP reading, searching, and sending.

---

## Vikunja Installation

## Features

- **All-in-One**: Runs both the Vikunja API and Frontend.
- **SQLite Database**: Lightweight and easy to backup (no separate database container required).
- **Home Assistant Integration**: Installs directly as an Add-on.

## Installation / Deployment

### Prerequisites
- A running instance of Home Assistant OS or Supervised.

### Steps to Install

1.  **Add Repository**:
    - Go to your Home Assistant instance.
    - Navigate to **Settings** -> **Add-ons** -> **Add-on Store**.
    - Click the three dots in the top right corner and select **Repositories**.
    - Add the URL of this GitHub repository: `https://github.com/Langohr23/vikunja-ha-addon`
    - Click **Add**.

2.  **Install Add-on**:
    - Reload the Add-on Store (if necessary).
    - Find "Vikunja All-in-One" in the list.
    - Click on it and select **Install**.

3.  **Configuration**:
    - Once installed, go to the **Configuration** tab.
    - Review the default options. The `PublicURL` should match your Home Assistant URL (e.g., `http://homeassistant.local:8123` or your external URL).
    - Save any changes.

4.  **Start**:
    - Go to the **Info** tab and click **Start**.
    - Check the **Log** tab to ensure the service starts correctly.
    - Once running, click **Open Web UI** to access Vikunja.

## First Time Setup

When you access Vikunja for the first time, you'll need to create your admin account:

1. **No Default Credentials**: Vikunja doesn't come with pre-configured username/password.
2. **Register Your Admin Account**:
   - Click on **"Register"** or **"Sign up"** on the Vikunja web interface.
   - Choose your username, email, and password.
   - The first user to register automatically becomes an administrator.
3. **Optional - Disable Public Registration**:
   - After creating your admin account, you can disable public registration for security.
   - Go to the Add-on **Configuration** tab and set `EnableRegistration` to `false`.
   - Restart the add-on for the changes to take effect.

## Configuration Options

| Option | Description | Default |
| :--- | :--- | :--- |
| `PublicURL` | The public URL of your Vikunja instance. | `http://homeassistant.local:3456` |
| `EnableRegistration` | Allow new users to register accounts. Set to `false` after creating your admin account for security. | `true` |
| `env_vars` | List of custom environment variables (`name` and `value`) to pass to Vikunja. | `[]` |

### Custom Environment Variables (Vikunja)
You can configure any Vikunja setting (like OIDC, LDAP, Redis, custom limits) using the `env_vars` option in the Add-on Configuration tab:
```yaml
env_vars:
  - name: VIKUNJA_SERVICE_TIMEZONE
    value: "Europe/Berlin"
  - name: VIKUNJA_AUTH_LOCAL_ENABLED
    value: "true"
```

## Support

If you encounter issues, please check the Add-on logs and report bugs in the [Issues](https://github.com/Langohr23/vikunja-ha-addon/issues) section of this repository.

---

## Joplin Server Installation

### Steps to Install

1.  **Add Repository**:
    - If you haven't already, add `https://github.com/Langohr23/vikunja-ha-addon` to your Home Assistant Add-on Store repositories.
2.  **Install Add-on**:
    - Find "Joplin Server All-in-One" in the list.
    - Click on it and select **Install**.
### Joplin Server Setup
1.  **Installation**: Add this repository to Home Assistant and install "Joplin Server".
2.  **Configuration**: Set `APP_BASE_URL` to your external URL (e.g., `https://joplin.yourdomain.com`).
3.  **Email Configuration (Important)**: Joplin requires an email server to change passwords or reset them.
    *   Set `MailerEnabled` to `true`.
    *   Fill in your SMTP details (`MailerHost`, `MailerUser`, etc.).
    *   Set `AdminEmail` to your real email address. The addon will automatically update the admin account's email to this value on start.
4.  **Custom Environment Variables (`env_vars`)**:
    *   You can set additional Joplin Server environment variables via the `env_vars` option in the Configuration tab:
    ```yaml
    env_vars:
      - name: STORAGE_DRIVER
        value: "Database"
      - name: MAX_SAVE_FILE_SIZE
        value: "500MB"
    ```
5.  **Login**: Use `admin@localhost` (or your configured `AdminEmail`) and password `admin`.
6.  **Change Password**: After setting up the Mailer, you can change the password in the "User" section of the Joplin web UI.

> [!TIP]
> If you don't have an SMTP server, you can use a service like SendGrid, Mailgun, or even a Gmail account (with an App Password).

---

## Antigravity Remote Installation

Runs the Google Antigravity CLI (`agy`) with **Remote Control** enabled, allowing you to use local-network MCP servers (Streamable HTTP/SSE or `stdio`) from Gemini Remote (`https://antigravity.google`).

### First-Time Google Sign-In (Web UI)
1. Start the **Antigravity Remote** add-on.
2. Click **Open Web UI** (Home Assistant Ingress) to open the built-in web terminal.
3. Run `agy` (without arguments) and open the printed Google OAuth URL in your browser to sign in. Exit the CLI afterwards with `/exit` or `Ctrl+D Ctrl+D`.
4. Once signed in, the add-on automatically starts `agy remote-control` within 15 seconds.

### Configuration Options

| Option | Description | Default |
| :--- | :--- | :--- |
| `instance_name` | Name shown in Antigravity Remote Control. | `"Home Assistant"` |
| `api_key` | Optional `GEMINI_API_KEY` for Gemini API authentication. | `""` |
| `workspace_dir` | Working directory inside the container. | `"/data/workspace"` |
| `puid` | UID to run `agy` and the web terminal as (`0`–`65534`). | `1000` |
| `pgid` | GID to run `agy` and the web terminal as (`0`–`65534`). | `1000` |
| `enable_web_terminal` | Enable Ingress Web Terminal (`ttyd`). Set to `false` after setup to save RAM. | `true` |
| `mcp_servers` | List of local/remote MCP servers (`name`, `server_url`, `auth_header`, `command`, `args`). | `[]` |
| `mcp_config_json` | Optional raw JSON for `/data/home/.gemini/config/mcp_config.json` (must contain `"mcpServers"`). | `""` |
| `env_vars` | List of custom environment variables (`name` and `value`). | `[]` |

> [!NOTE]
> For least-privilege isolation, **Antigravity Remote** does not mount `/config` or request Supervisor/Home Assistant API access, and runs `agy` as unprivileged UID/GID `1000` by default. Interact with Home Assistant through an MCP server (such as `ha-mcp`). If upgrading from an earlier version with a custom root-owned `workspace_dir` outside `/data/workspace`, move it under `/data/workspace`, grant the configured `puid`/`pgid` access, or set `puid: 0` and `pgid: 0`.

### Example `mcp_servers` Configuration
```yaml
mcp_servers:
  - name: "homeassistant-mcp"
    server_url: "http://192.168.1.50:8080/mcp"
    auth_header: "Bearer your-token"
```

---

## Outlook.com MCP Server Installation

Runs [`mpalermiti/outlook-mcp`](https://github.com/mpalermiti/outlook-mcp) (`outlook-graph-mcp`) wrapped with [`mcp-proxy`](https://github.com/sparfenyuk/mcp-proxy) on port `8080` (`/mcp`), plus an optional Home Assistant Ingress Web Terminal (`enable_web_terminal`, can be set to `false` after setup to save RAM).

1. **Azure App Registration**:
   - Create an App Registration in the [Azure Portal](https://portal.azure.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade) (or [Microsoft Entra](https://entra.microsoft.com/)).
   - **Supported account types**: *Accounts in any organizational directory and personal Microsoft accounts* (or *Personal Microsoft accounts only*).
   - Under **Authentication**, set **Allow public client flows** to **Yes** and save.
   - Under **API permissions → Microsoft Graph → Delegated permissions**, add: `Mail.ReadWrite`, `Mail.Send`, `Calendars.ReadWrite`, `Contacts.ReadWrite`, `Tasks.ReadWrite`, `MailboxSettings.Read`, `User.Read`.
2. **Configure & Start Add-on**:
   - Set `outlook_client_id` in the add-on **Configuration** tab (keep `outlook_tenant_id` as `"consumers"` for personal accounts).
   - Start the add-on (`start.sh` automatically persists `/root/.outlook-mcp` to `/data/outlook-mcp` and writes `config.json`).
3. **Device-Code Sign-In**:
   - Click **Open Web UI** in Home Assistant and run `outlook-mcp auth`.
   - Open the printed URL (`https://microsoft.com/devicelogin`), enter the device code, and sign in with your Outlook.com account.
   - *(Optional)* Set `enable_web_terminal: false` afterwards and restart the add-on to save RAM.
4. **Connect to Antigravity Remote**:
   - Add the server under `mcp_servers` in **Antigravity Remote → Configuration** and restart `antigravity_remote`:
     ```yaml
     mcp_servers:
       - name: "outlook"
         server_url: "http://c135c0e6-outlook-mcp:8080/mcp"
     ```
     *(You can also use `http://<homeassistant-ip>:8080/mcp`.)*

---

## IMAP/SMTP Email MCP Server Installation

Runs [`codefuturist/email-mcp`](https://github.com/codefuturist/email-mcp) wrapped with `supergateway` on port `8081` (`/mcp`), plus a Home Assistant Ingress Web Terminal for interactive account setup.

1. Start the add-on and click **Open Web UI**.
2. Run `email-mcp setup` (or `email-mcp account add` and `email-mcp test`) to configure your IMAP/SMTP mailboxes.
3. Once `/data/email-mcp/config.toml` exists, the MCP server starts automatically within 10 seconds.
4. Connect `antigravity_remote` to `http://<homeassistant-ip>:8081/mcp`.
