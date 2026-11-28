#!/usr/bin/env bash
# Connects the SubWallet sync server (systemd) to OpenClaw for voice quick add.
# If this machine has no sync server yet, it offers to install one here first.
#
# Run it on the server, as the user that runs the OpenClaw Gateway:
#   bash <(curl -fsSL https://raw.githubusercontent.com/M2-King/SubWallet/claude/fervent-wright-xo8670/server/setup-openclaw.sh)
#
# It never restarts OpenClaw and never changes its token or auth mode, so apps that are
# already connected to OpenClaw keep working. Only the subwallet-sync service restarts.
# Safe to run again.
set -euo pipefail

RAW="https://raw.githubusercontent.com/M2-King/SubWallet/claude/fervent-wright-xo8670/server"
UNIT="subwallet-sync"
SERVER_PY="/opt/subwallet-sync/subwallet_sync_server.py"
ENV_DIR="/etc/subwallet-sync"
ENV_FILE="$ENV_DIR/openclaw.env"
DROPIN_DIR="/etc/systemd/system/$UNIT.service.d"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\n\033[31m%s\033[0m\n' "$*" >&2; exit 1; }
SUDO=""
[ "$(id -u)" -eq 0 ] || SUDO="sudo"

command -v openclaw >/dev/null || fail "找不到 openclaw 命令。请用运行 OpenClaw Gateway 的那个用户来执行。"
command -v python3 >/dev/null || fail "这台机器没有 python3，先执行：apt install -y python3"

port_used() { ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1\$"; }

INSTALLED=""
NEW_TOKEN=""
NEW_PORT=""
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
say "2/5 打开 OpenClaw 的 OpenAI 兼容接口（不用重启 Gateway）"
openclaw config set gateway.http.endpoints.chatCompletions.enabled true --strict-json

# ---------------------------------------------------------------- 3
say "3/5 OpenClaw Gateway token"
TOKEN=""
if $SUDO test -s "$ENV_FILE" && $SUDO grep -q '^OPENCLAW_TOKEN=.' "$ENV_FILE"; then
  read -rp "已经保存过 token，要换成新的吗？[y/N] " ans
  case "$ans" in y|Y) ;; *) echo "保留已保存的 token。";; esac
  [[ "$ans" =~ ^[yY]$ ]] || TOKEN="keep"
fi
if [ -z "$TOKEN" ]; then
  echo "下面是你的 Gateway token（只显示在你自己的终端里）："
  if ! openclaw gateway auth-token --show; then
    fail "OpenClaw 没有返回 token。为了不影响已经连着 OpenClaw 的其他 App，脚本不会去生成或修改 token。把上面的输出发给 Claude 就行。"
  fi
  read -rsp "把上面的 token 粘贴到这里，然后按回车（输入时不会显示）： " TOKEN
  echo
  TOKEN="$(printf '%s' "$TOKEN" | tr -d '[:space:]')"
  [ -n "$TOKEN" ] || fail "没有输入 token。"
  $SUDO mkdir -p "$ENV_DIR"
  $SUDO install -m 600 /dev/null "$ENV_FILE"
  printf 'OPENCLAW_TOKEN=%s\n' "$TOKEN" | $SUDO tee "$ENV_FILE" >/dev/null
  echo "token 已保存到 $ENV_FILE（只有 root 能读）"
fi
unset TOKEN

# ---------------------------------------------------------------- 4
say "4/5 让同步服务读取 token 并重启（OpenClaw 不重启）"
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

echo "向 OpenClaw 发一句测试（最多等 2 分钟）…"
reply="$(curl -s --max-time 130 -H "Authorization: Bearer $SWTOKEN" -H 'Content-Type: application/json' \
  -d '{"messages":[{"role":"user","content":"Reply with just the word: ok"}]}' \
  "http://127.0.0.1:$PORT/v1/assist" || true)"
echo "回复：${reply:0:300}"

if ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE '^(0\.0\.0\.0|\*|\[::\]):18789$'; then
  echo
  echo "⚠ OpenClaw 在所有网卡上监听 18789。请确认 ufw 和云服务器安全组都没有对外放行 18789。"
fi

case "$reply" in
  *'"content"'*) ;;
  *) fail "OpenClaw 没有正常回复。把上面的输出发给 Claude（里面不含 token）。";;
esac

if [ -n "$INSTALLED" ]; then
  if command -v ufw >/dev/null && $SUDO ufw status 2>/dev/null | grep -q "Status: active"; then
    $SUDO ufw allow "$NEW_PORT/tcp" >/dev/null && echo "ufw 已放行 $NEW_PORT/tcp"
  fi
  IP="$(curl -s --max-time 3 http://metadata.tencentyun.com/latest/meta-data/public-ipv4 2>/dev/null || true)"
  [[ "$IP" =~ ^[0-9.]+$ ]] || IP="<这台服务器的公网IP>"
  say "完成 ✅ 同步服务已装在这台机器上"
  echo "1. 在云服务器控制台的防火墙/安全组里放行 TCP $NEW_PORT"
  echo "2. 两台设备都打开 SubWallet →「设置 → 自己的服务器 → 地址、令牌和密钥」，改成："
  echo "   地址：http://$IP:$NEW_PORT"
  echo "   令牌：$NEW_TOKEN"
  echo "   加密密钥：不用改，保持原来那个"
  echo "   点「测试并连接」后，数据会自动上传到这台新服务器。"
else
  say "完成 ✅ 打开 SubWallet →「设置 → 自己的服务器」，「语音添加」应显示「OpenClaw · 已开启」。"
fi
