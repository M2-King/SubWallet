# SubWallet sync server

A tiny, dependency-free server that lets SubWallet sync between your devices
through your own cloud server. The app encrypts everything on the phone before
uploading, so the server only stores ciphertext and never sees your subscriptions.

## Run it (pick one)

Generate a token first, for example:

```bash
openssl rand -hex 24
```

**Docker**

```bash
cd server
# put your token into docker-compose.yml (SUBWALLET_TOKEN)
docker compose up -d --build
```

**Plain Python 3 (no packages needed)**

```bash
SUBWALLET_TOKEN=<your-token> python3 subwallet_sync_server.py --port 8787 --data ./data
```

**systemd (keeps running after reboot)**

```bash
sudo mkdir -p /opt/subwallet-sync
sudo cp subwallet_sync_server.py /opt/subwallet-sync/
# edit the token in subwallet-sync.service first
sudo cp subwallet-sync.service /etc/systemd/system/
sudo systemctl enable --now subwallet-sync
```

Open the port in your cloud provider's firewall / security group (TCP 8787),
then check it from anywhere:

```bash
curl http://<server-ip>:8787/v1/health   # -> ok
```

## In SubWallet

Settings → Server Sync:

- **Server address**: `http://<server-ip>:8787`, or your HTTPS URL if you put it behind a reverse proxy.
- **Access token**: the token above.
- **Encryption key**: tap "Create" on the first device, then copy it and enter it on the other devices.

## HTTPS (optional, recommended if you have a domain)

Data is already end-to-end encrypted, but HTTPS also hides the access token.
With Caddy, this gets you automatic certificates:

```
sync.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

## Voice quick add with OpenClaw (optional)

SubWallet can turn a sentence like "I have Soda Music, QQ Music renews around
the 23rd, and I started YouTube yesterday" into subscriptions with their start
and renewal dates. The server forwards that request to your
[OpenClaw](https://openclaw.ai) Gateway, so the Gateway itself stays on
loopback and is never exposed to the internet.

On the server, with the Gateway running, either run the setup script (systemd
installs; it never restarts OpenClaw or touches its token):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/M2-King/SubWallet/claude/fervent-wright-xo8670/server/setup-openclaw.sh)
```

or do it by hand:

```bash
openclaw config set gateway.http.endpoints.chatCompletions.enabled true
openclaw gateway auth-token --show
```

Put that token in an environment file the service reads (systemd):

```bash
sudo mkdir -p /etc/subwallet-sync
sudo install -m 600 /dev/null /etc/subwallet-sync/openclaw.env
echo 'OPENCLAW_TOKEN=<gateway token>' | sudo tee /etc/subwallet-sync/openclaw.env >/dev/null
sudo systemctl daemon-reload && sudo systemctl restart subwallet-sync
journalctl -u subwallet-sync -n 5    # -> "Voice quick add: on"
```

Optional variables: `OPENCLAW_URL` (default
`http://127.0.0.1:18789/v1/chat/completions`) and `OPENCLAW_MODEL` (default
`openclaw/default`, or `openclaw/<agentId>` for a specific agent). In Docker,
`127.0.0.1` is the container itself, so point `OPENCLAW_URL` at the host or
use host networking.

Unlike your synced data, what you say here is not end-to-end encrypted: the
server, OpenClaw and its model provider see the text. Use HTTPS (below) so it
is at least encrypted on the way.

## API

All requests except `/v1/health` need `Authorization: Bearer <token>`.

| Method | Path | Notes |
|---|---|---|
| GET | `/v1/health` | `ok` |
| GET | `/v1/blob/<vault>` | 200 with body and ETag, or 404 |
| PUT | `/v1/blob/<vault>` | `If-Match: "<etag>"` or `If-None-Match: *`; 412 on conflict |
| GET | `/v1/assist` | `{"enabled": true}` when OpenClaw is configured |
| POST | `/v1/assist` | `{"messages": [...]}` → `{"content": "..."}`, forwarded to OpenClaw |
