#!/usr/bin/env bash
# Connects the SubWallet sync server (systemd) to OpenClaw for voice quick add.
# If this machine has no sync server yet, it offers to install one here first.
#
# Run it on the server, as the user that runs the OpenClaw Gateway:
#   bash <(curl -fsSL https://raw.githubusercontent.com/M2-King/SubWallet/claude/fervent-wright-xo8670/server/setup-openclaw.sh)
#
# It never changes OpenClaw's token or auth mode, so apps that are already connected
# to OpenClaw keep working. If your OpenClaw version needs a Gateway restart to turn
# the endpoint on, it asks first and uses a safe restart (after running work drains).
# Safe to run again.
set -euo pipefail

RAW="https://raw.githubusercontent.com/M2-King/SubWallet/claude/fervent-wright-xo8670/server"
UNIT="subwallet-sync"
SERVER_PY="/opt/subwallet-sync/subwallet_sync_server.py"
ENV_DIR="/etc/subwallet-sync"
ENV_FILE="$ENV_DIR/openclaw.env"
DROPIN_DIR="/etc/systemd/system/$UNIT.service.d"
OC_STATE="${OPENCLAW_STATE_DIR:-$HOME/.openclaw}"
OC_CONFIG="${OPENCLAW_CONFIG_PATH:-$OC_STATE/openclaw.json}"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
SUDO=""
[ "$(id -u)" -eq 0 ] || SUDO="sudo"

command -v openclaw >/dev/null || fail "找不到 openclaw 命令。请用运行 OpenClaw Gateway 的那个用户来执行。"
command -v python3 >/dev/null || fail "这台机器没有 python3，先执行：apt install -y python3"

port_used() { ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1\$"; }

# Prints the Gateway token from OpenClaw's config or env files (never from logs), or nothing.
find_gateway_token() {
  python3 -I - "$OC_CONFIG" "$OC_STATE/.env" "$HOME/.config/openclaw/gateway.env" <<'PY'
import json, re, sys

def strip_comments(text):
    """Removes // and /* */ comments (JSON5) without touching strings."""
    out, i, n, quote = [], 0, len(text), None
    while i < n:
        c = text[i]
        if quote:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 1
            elif c == quote:
                quote = None
        elif c in "\"'":
            quote = c
            out.append(c)
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        else:
            out.append(c)
        i += 1
    return "".join(out)

def block_after(text, key, start=0):
    """Text of the {...} object that follows `key:` (JSON or JSON5), or None."""
    m = re.compile(r'["\']?%s["\']?\s*:\s*\{' % key).search(text, start)
    if not m:
        return None, -1
    i, depth, quote, esc = m.end() - 1, 0, None, False
    for j in range(i, len(text)):
        c = text[j]
        if quote:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == quote:
                quote = None
        elif c in "\"'":
            quote = c
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[i:j + 1], m.start()
    return None, -1

def from_config(path):
    try:
        raw = open(path, encoding="utf-8").read()
    except OSError:
        return ""
    try:
        tok = json.loads(raw).get("gateway", {}).get("auth", {}).get("token", "")
        return tok if isinstance(tok, str) else ""
    except ValueError:
        pass
    raw = strip_comments(raw)
    gw, _ = block_after(raw, "gateway")
    auth, _ = block_after(gw or "", "auth")
    if not auth:
        return ""
    inner = auth[1:-1]
    # drop nested objects so a token inside e.g. rateLimit is never picked
    while True:
        sub, _ = block_after(inner, r"[A-Za-z_$][\w$]*")
        if not sub:
            break
        inner = inner.replace(sub, "null", 1)
    m = re.search(r'["\']?token["\']?\s*:\s*["\']([^"\']+)["\']', inner)
    return m.group(1) if m else ""

def from_env(path):
    try:
        for line in open(path, encoding="utf-8"):
            m = re.match(r'\s*(?:export\s+)?OPENCLAW_GATEWAY_TOKEN\s*=\s*["\']?([^"\'\s#]+)', line)
            if m:
                return m.group(1)
    except OSError:
        pass
    return ""

tok = from_config(sys.argv[1]) or from_env(sys.argv[2]) or from_env(sys.argv[3])
if tok and not tok.startswith("${"):
    print(tok.strip())
PY
}

INSTALLED=""
if ! systemctl cat "$UNIT" >/dev/null 2>&1; then
  say "这台机器上还没有 SubWallet 同步服务"
  read -rp "在这台机器上安装吗？[Y/n] " ans
  [[ "$ans" =~ ^[nN]$ ]] && fail "已取消。"
  NEW_PORT=8790
  while port_used "$NEW_PORT"; do NEW_PORT=$((NEW_PORT + 1)); done
  NEW_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(24))')"
  $SUDO mkdir -p "$(dirname "$SERVER_PY")"
  $SUDO tee "/etc/systemd/system/$UNIT.service" >/dev/null <<UNITEOF
[Unit]
Description=SubWallet sync server
After=network-online.target

[Service]
Environment=SUBWALLET_TOKEN=$NEW_TOKEN
Environment=SUBWALLET_PORT=$NEW_PORT
Environment=SUBWALLET_DATA=/var/lib/subwallet-sync
ExecStart=/usr/bin/python3 $SERVER_PY
Restart=always
DynamicUser=yes
StateDirectory=subwallet-sync

[Install]
WantedBy=multi-user.target
UNITEOF
  $SUDO chmod 600 "/etc/systemd/system/$UNIT.service"
  INSTALLED=1
  echo "将安装在端口 $NEW_PORT"
fi

# ---------------------------------------------------------------- 1
say "1/5 更新 SubWallet 同步服务"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
for i in 1 2 3 4 5 6 7 8 9 10; do
  curl -fsSL "$RAW/subwallet_sync_server.py?t=$(date +%s)" -o "$tmp" || true
  if grep -q '/v1/assist' "$tmp" 2>/dev/null; then break; fi
  echo "GitHub 还在返回旧文件，30 秒后重试（$i/10）…"
  sleep 30
done
grep -q '/v1/assist' "$tmp" || fail "没拿到新版服务文件，过几分钟再运行一次。"
python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' "$tmp" || fail "下载的文件不完整，再运行一次。"
if [ -f "$SERVER_PY" ] && ! cmp -s "$tmp" "$SERVER_PY"; then
  $SUDO cp "$SERVER_PY" "$SERVER_PY.bak"
  echo "旧版本已备份到 $SERVER_PY.bak"
fi
$SUDO install -m 644 "$tmp" "$SERVER_PY"
echo "已更新 $SERVER_PY"

# ---------------------------------------------------------------- 2
say "2/5 打开 OpenClaw 的 OpenAI 兼容接口"
if ! out="$(openclaw config set gateway.http.endpoints.chatCompletions.enabled true --strict-json 2>&1)"; then
  printf '%s\n' "$out"
  fail "OpenClaw 没能修改这个设置。把上面的输出发给 Claude。"
fi
printf '%s\n' "$out" | grep -iE "updated|unchanged|already|restart" || true
if printf '%s' "$out" | grep -qi "restart the gateway"; then
  echo
  echo "你的 OpenClaw 版本需要重启 Gateway 才会生效。"
  echo "会用安全重启：等正在进行的任务跑完再重启，其他 App 会断开几秒然后自动重连，token 不变。"
  read -rp "现在重启 Gateway 吗？[Y/n] " ans
  if [[ "$ans" =~ ^[nN]$ ]]; then
    echo "先不重启。之后执行 openclaw gateway restart --safe，再重新运行这个脚本。"
  else
    openclaw gateway restart --safe || openclaw gateway restart
  fi
fi

# ---------------------------------------------------------------- 3
say "3/5 OpenClaw Gateway token"
KEEP=""
if $SUDO test -s "$ENV_FILE" && $SUDO grep -q '^OPENCLAW_TOKEN=.' "$ENV_FILE"; then
  read -rp "已经保存过 token，要重新读取吗？[y/N] " ans
  [[ "$ans" =~ ^[yY]$ ]] || KEEP=1
fi
if [ -n "$KEEP" ]; then
  echo "保留已保存的 token。"
else
  TOKEN="$(find_gateway_token || true)"
  if [ -n "$TOKEN" ]; then
    echo "已从 OpenClaw 的配置里读到 token（不显示）。"
  else
    echo "没在 $OC_CONFIG 或 OpenClaw 的 .env 里找到 token。"
    openclaw gateway auth-token --show 2>/dev/null || true
    echo "如果上面没有显示 token，可以在 OpenClaw 控制台（Control UI）的设置里找到它。"
    read -rsp "粘贴 Gateway token 后按回车（输入时不会显示；直接回车则退出）： " TOKEN
    echo
  fi
  TOKEN="$(printf '%s' "$TOKEN" | tr -d '[:space:]')"
  [ -n "$TOKEN" ] || fail "没有拿到 token。脚本不会去生成或修改 OpenClaw 的 token。把上面的输出发给 Claude。"
  $SUDO mkdir -p "$ENV_DIR"
  $SUDO install -m 600 /dev/null "$ENV_FILE"
  printf 'OPENCLAW_TOKEN=%s\n' "$TOKEN" | $SUDO tee "$ENV_FILE" >/dev/null
  unset TOKEN
  echo "token 已保存到 $ENV_FILE（只有 root 能读）"
fi

# ---------------------------------------------------------------- 4
say "4/5 让同步服务读取 token 并重启"
$SUDO mkdir -p "$DROPIN_DIR"
printf '[Service]\nEnvironmentFile=%s\n' "$ENV_FILE" | $SUDO tee "$DROPIN_DIR/openclaw.conf" >/dev/null
$SUDO systemctl daemon-reload
$SUDO systemctl enable "$UNIT" >/dev/null 2>&1 || true
$SUDO systemctl restart "$UNIT"
sleep 2
$SUDO journalctl -u "$UNIT" -n 3 --no-pager -o cat || true

# ---------------------------------------------------------------- 5
say "5/5 测试"
envs="$(systemctl show "$UNIT" -p Environment --value | tr ' ' '\n')"
PORT="$(printf '%s\n' "$envs" | sed -n 's/^SUBWALLET_PORT=//p')"
PORT="${PORT:-8787}"
SWTOKEN="$(printf '%s\n' "$envs" | sed -n 's/^SUBWALLET_TOKEN=//p')"
[ -n "$SWTOKEN" ] || fail "没在服务配置里找到 SUBWALLET_TOKEN。"

status="$(curl -s --max-time 10 -H "Authorization: Bearer $SWTOKEN" "http://127.0.0.1:$PORT/v1/assist" || true)"
echo "状态：$status"
case "$status" in
  *'"enabled": true'*) ;;
  *) fail "同步服务没有读到 OpenClaw token。把上面的输出发给 Claude。";;
esac

echo "向 OpenClaw 发一句测试（Gateway 刚重启的话会多等一会儿）…"
reply=""
for i in 1 2 3 4 5 6 7 8; do
  reply="$(curl -s --max-time 130 -H "Authorization: Bearer $SWTOKEN" -H 'Content-Type: application/json' \
    -d '{"messages":[{"role":"user","content":"Reply with just the word: ok"}]}' \
    "http://127.0.0.1:$PORT/v1/assist" || true)"
  case "$reply" in
    *'"upstream": 404'*|*"Can't reach OpenClaw"*) sleep 15 ;;
    *) break ;;
  esac
done
echo "回复：${reply:0:300}"

if ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE '^(0\.0\.0\.0|\*|\[::\]):18789$'; then
  echo
  echo "⚠ OpenClaw 在所有网卡上监听 18789。请确认 ufw 和云服务器安全组都没有对外放行 18789。"
fi

case "$reply" in
  *'"content"'*) ;;
  *'"upstream": 404'*) fail "OpenClaw 的接口还没生效：重启 Gateway（openclaw gateway restart --safe）后再运行一次这个脚本。";;
  *) fail "OpenClaw 没有正常回复。把上面的输出发给 Claude（里面不含 token）。";;
esac

if [ -n "$INSTALLED" ] && command -v ufw >/dev/null && $SUDO ufw status 2>/dev/null | grep -q "Status: active"; then
  $SUDO ufw allow "$PORT/tcp" >/dev/null && echo "ufw 已放行 $PORT/tcp"
fi
IP="$(curl -s --max-time 3 http://metadata.tencentyun.com/latest/meta-data/public-ipv4 2>/dev/null || true)"
[[ "$IP" =~ ^[0-9.]+$ ]] || IP="<这台服务器的公网IP>"

say "完成 ✅"
echo "SubWallet 里「设置 → 自己的服务器 → 地址、令牌和密钥」要填的是："
echo "   地址：http://$IP:$PORT"
echo "   令牌：$SWTOKEN"
echo "   加密密钥：不用改，保持原来那个"
echo "如果同步服务是刚装在这台机器上的：先在云服务器控制台的防火墙/安全组里放行 TCP $PORT，"
echo "再在两台设备上改成上面的地址和令牌，点「测试并连接」，数据会自动上传到这里。"
echo "改好后「语音添加」那一行应显示「OpenClaw · 已开启」。"
