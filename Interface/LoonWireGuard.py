"""Loon plugin subscription for WireGuard networking (Tailscale alternative).

Config is written by scripts/loon-wg-setup.sh into the secrets volume as
loon-wg.json: {endpoint, server_public_key, phone_private_key, phone_ip,
server_ip, subnet, token}. Environment variables override individual fields:
SIDERELAY_WG_ENDPOINT, SIDERELAY_WG_SERVER_PUBKEY, SIDERELAY_WG_PHONE_PRIVKEY,
SIDERELAY_WG_PHONE_IP, SIDERELAY_WG_SERVER_IP, SIDERELAY_WG_TOKEN.
"""
import hmac
import html
import json
import os
from pathlib import Path
from urllib.parse import quote

SECRETS = Path(os.environ.get("SIDERELAY_SECRETS_DIR", "/var/lib/siderelay-secrets"))
CONFIG = SECRETS / "loon-wg.json"

def config():
    data = {}
    try:
        data = json.loads(CONFIG.read_text())
    except (OSError, ValueError):
        pass
    env = {
        "endpoint": "SIDERELAY_WG_ENDPOINT",
        "server_public_key": "SIDERELAY_WG_SERVER_PUBKEY",
        "phone_private_key": "SIDERELAY_WG_PHONE_PRIVKEY",
        "phone_ip": "SIDERELAY_WG_PHONE_IP",
        "server_ip": "SIDERELAY_WG_SERVER_IP",
        "token": "SIDERELAY_WG_TOKEN",
    }
    for key, name in env.items():
        if os.environ.get(name):
            data[key] = os.environ[name]
    data.setdefault("phone_ip", "10.8.0.2")
    data.setdefault("server_ip", "10.8.0.1")
    data.setdefault("subnet", "10.8.0.0/24")
    return data

def ready(cfg):
    return all(cfg.get(k) for k in ("endpoint", "server_public_key", "phone_private_key", "token"))

def plugin_text(cfg):
    return f"""#!name=SideRelay 组网 (WireGuard)
#!desc=手机经 Loon 的 WireGuard 节点连 VPS，SideRelay 容器经隧道到达手机配对服务续签，不用 Tailscale、不占额外 VPN 名额
[General]
include-tun = {cfg['subnet']}
ipv6-vif = off
[Proxy]
SideRelay-WG = wireguard,interface-ip={cfg['phone_ip']},private-key="{cfg['phone_private_key']}",mtu=1280,keepalive=25,peers=[{{public-key="{cfg['server_public_key']}",allowed-ips="{cfg['subnet']}",endpoint={cfg['endpoint']}}}]
[Rule]
IP-CIDR,{cfg['subnet']},SideRelay-WG,no-resolve
"""

def token_ok(cfg, given):
    return bool(cfg.get("token")) and hmac.compare_digest(str(cfg["token"]).encode(), given.encode())

def page_html(cfg, host):
    if not ready(cfg):
        body = """<p>尚未配置。先在 VPS 宿主机运行 <code>scripts/loon-wg-setup.sh</code>，
        它会生成 WireGuard 密钥、写好服务端配置，并把订阅配置写入 secrets 卷。</p>"""
    else:
        sub = f"http://{host}/loon/{cfg['token']}.plugin"
        loon = "loon://import?plugin=" + quote(sub, safe="")
        body = f"""<p>Loon 插件订阅链接（在 Loon 里按 URL 导入插件）：</p>
        <p><code>{html.escape(sub)}</code></p>
        <p><a href="{html.escape(loon)}">一键导入 Loon</a></p>
        <p>导入后启用插件并重连 Loon。面板里添加设备时 IP 填 <code>{html.escape(cfg['phone_ip'])}</code>。
        续签时手机需在 Wi-Fi 下、Loon 开着；隧道靠 keepalive 保持，容器经宿主机 WG 接口主动连手机配对服务。</p>
        <p>订阅链接含手机私钥，不要外传；泄露后重跑 setup 脚本换密钥。</p>"""
    return f"""<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width"><title>Loon 组网 - SideRelay</title></head>
<body><main><h1>Loon 组网（替代 Tailscale）</h1>{body}</main></body></html>"""
