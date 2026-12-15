#!/bin/bash
# SideRelay Loon 组网: 宿主机 WireGuard 服务端 (替代 Tailscale)
# 手机经 Loon 的 WG 节点连入, 容器经宿主机 wg-siderelay 接口到达手机 10.8.0.2 配对服务。
set -e
[ "$(id -u)" = 0 ] || { echo "请用 root 运行"; exit 1; }
WG_PORT="${WG_PORT:-51821}"
ENDPOINT_HOST="${ENDPOINT_HOST:-$(curl -s4 --max-time 5 ifconfig.me || hostname -I | awk '{print $1}')}"
# Compose 给命名卷加项目名前缀(如 siderelay_siderelay_secrets), 不能写死卷名;
# 按 compose 标签找, 找不到说明还没 docker compose up 过, 配置写哪容器都读不到。
if [ -z "${SECRETS_DIR:-}" ]; then
  VOL=$(docker volume ls -q --filter label=com.docker.compose.volume=siderelay_secrets | head -n1)
  [ -n "$VOL" ] || VOL=$(docker volume ls -q | grep -E '(^|_)siderelay_secrets$' | head -n1 || true)
  [ -n "$VOL" ] || { echo "没找到 siderelay_secrets 卷: 先 docker compose up -d --no-build 起一次创建卷, 再重跑本脚本"; exit 1; }
  SECRETS_DIR=$(docker volume inspect "$VOL" -f '{{.Mountpoint}}')
fi
apt-get update -qq && apt-get install -y -qq wireguard-tools nftables curl python3 >/dev/null
mkdir -p /etc/wireguard "$SECRETS_DIR" && chmod 700 /etc/wireguard
if [ ! -f /etc/wireguard/siderelay-server.key ]; then
  wg genkey > /etc/wireguard/siderelay-server.key
  wg genkey > /etc/wireguard/siderelay-phone.key
  chmod 600 /etc/wireguard/siderelay-*.key
fi
SKEY=$(cat /etc/wireguard/siderelay-server.key); PKEY=$(cat /etc/wireguard/siderelay-phone.key)
SPUB=$(echo "$SKEY" | wg pubkey); PPUB=$(echo "$PKEY" | wg pubkey)
cat > /etc/wireguard/wg-siderelay.conf <<CONF
[Interface]
Address = 10.8.0.1/24
ListenPort = $WG_PORT
PrivateKey = $SKEY
[Peer]
PublicKey = $PPUB
AllowedIPs = 10.8.0.2/32
CONF
chmod 600 /etc/wireguard/wg-siderelay.conf
sysctl -w net.ipv4.ip_forward=1 >/dev/null
grep -q "net.ipv4.ip_forward=1" /etc/sysctl.conf || echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
wg-quick down wg-siderelay 2>/dev/null || true; wg-quick up wg-siderelay
systemctl enable wg-quick@wg-siderelay >/dev/null 2>&1 || true
# 容器(bridge/host) -> 手机: 转发 + 源地址伪装成 10.8.0.1, 手机 allowed-ips 只需隧道网段
nft delete table inet siderelay_wg 2>/dev/null || true
mkdir -p /etc/nftables.d
cat > /etc/nftables.d/siderelay-wg.nft <<'NFT'
table inet siderelay_wg {
  chain forward {
    type filter hook forward priority 0; policy accept;
    oifname "wg-siderelay" ip daddr 10.8.0.2 accept
    iifname "wg-siderelay" ip saddr 10.8.0.2 accept
  }
  chain postrouting {
    type nat hook postrouting priority 100; policy accept;
    oifname "wg-siderelay" ip daddr 10.8.0.2 masquerade
  }
}
NFT
nft -f /etc/nftables.d/siderelay-wg.nft
grep -q siderelay-wg /etc/nftables.conf 2>/dev/null || echo 'include "/etc/nftables.d/siderelay-wg.nft"' >> /etc/nftables.conf
systemctl enable nftables >/dev/null 2>&1 || true
TOKEN=$(python3 -c "import secrets;print(secrets.token_urlsafe(24))")
[ -f "$SECRETS_DIR/loon-wg.json" ] && TOKEN=$(python3 -c "import json;print(json.load(open('$SECRETS_DIR/loon-wg.json')).get('token',''))" 2>/dev/null || echo "$TOKEN")
python3 - "$SECRETS_DIR/loon-wg.json" "$ENDPOINT_HOST:$WG_PORT" "$SPUB" "$PKEY" "$TOKEN" <<'PY'
import json,sys,os
path,endpoint,spub,pkey,token=sys.argv[1:6]
json.dump({"endpoint":endpoint,"server_public_key":spub,"phone_private_key":pkey,
 "phone_ip":"10.8.0.2","server_ip":"10.8.0.1","subnet":"10.8.0.0/24","token":token},open(path,"w"))
os.chmod(path,0o600)
PY
echo "完成。安全组放行 UDP $WG_PORT。"
echo "面板打开 /_siderelay/loon 复制 Loon 插件订阅链接导入手机; 添加设备 IP 填 10.8.0.2。"
echo "订阅链接需面板端口能被手机访问(域名反代或临时开端口), 链接含私钥勿外传。"
