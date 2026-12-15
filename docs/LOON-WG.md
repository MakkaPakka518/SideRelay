# Loon 插件组网（替代 Tailscale）

手机不开 Tailscale，Loon 本身就是 VPN：Loon 里加一个 WireGuard 节点连 VPS，
SideRelay 容器经宿主机 WG 接口主动到达手机配对服务续签。Loon 不用关，不占额外 VPN 名额。

## 原理
- VPS 宿主机跑 WireGuard 服务端 `wg-siderelay`，隧道网段 10.8.0.0/24，服务端 10.8.0.1，手机固定 10.8.0.2。
- Loon 插件含 WG 节点 + `IP-CIDR,10.8.0.0/24,SideRelay-WG` 规则 + include-tun，keepalive=25 保持隧道。
- 容器用 `compose.loon.yaml` 的 host 网络，经宿主机路由到 10.8.0.2；nftables 转发+masquerade 让手机看到的源是 10.8.0.1。
- 面板添加设备时 IP 填 `10.8.0.2`（代替 Tailscale IP）。

## 部署
1. 先有镜像：fork 的 Actions 手动触发 Publish Docker release（version 填与 Info.plist 一致的 1.28.10），下载 release 里的镜像包+`compose.yaml`+`compose.loon.yaml`+`loon-wg-setup.sh`；`docker load` 后先 `docker compose up -d --no-build` 起一次创建数据卷（上游原版镜像没有汉化/Loon 页，别下错）。
2. VPS root 运行 `loon-wg-setup.sh`（生成密钥、WG 服务端、nftables，把订阅配置写进 secrets 卷 `loon-wg.json`；脚本按标签自动找带项目名前缀的卷）。安全组放行 UDP 51821（`WG_PORT` 可改，`ENDPOINT_HOST` 可指定域名）。
3. 用 host 网络重启：`docker compose -f compose.yaml -f compose.loon.yaml up -d --no-build`
4. 面板打开 `/_siderelay/loon`，复制插件订阅链接（`/loon/<token>.plugin`）在 Loon 里按 URL 导入，或点一键导入。订阅链接要手机能访问到面板端口（域名反代或临时开端口）；链接含手机私钥，勿外传。
5. 启用插件、重连 Loon，面板添加设备 IP 填 10.8.0.2，导入配对文件后试 Refresh。

## 配置覆盖
环境变量可覆盖 `loon-wg.json`：`SIDERELAY_WG_ENDPOINT`、`SIDERELAY_WG_SERVER_PUBKEY`、
`SIDERELAY_WG_PHONE_PRIVKEY`、`SIDERELAY_WG_PHONE_IP`、`SIDERELAY_WG_SERVER_IP`、`SIDERELAY_WG_TOKEN`。

## 限制与未验证
- 续签仍要求手机 Wi-Fi 下配对服务可达（官方对 Tailscale 的实测结论，WG 隧道同理推断）。
- 未真机验证：Loon WG 节点语法（按 Loon 文档 wireguard 节点格式写）、容器到手机配对端口连通性、隧道在 Loon 切节点/锁屏后的保持情况。
- 隧道靠 Loon 节点 keepalive 维持；若 Loon 未触发该节点连接，先在手机访问一次 10.8.0.1 触发建连再续签。
