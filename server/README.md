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

## API

All requests except `/v1/health` need `Authorization: Bearer <token>`.

| Method | Path | Notes |
|---|---|---|
| GET | `/v1/health` | `ok` |
| GET | `/v1/blob/<vault>` | 200 with body and ETag, or 404 |
| PUT | `/v1/blob/<vault>` | `If-Match: "<etag>"` or `If-None-Match: *`; 412 on conflict |
