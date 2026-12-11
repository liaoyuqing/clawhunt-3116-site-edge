# 上线检查清单（24 项）

逐项在目标环境执行并记录结果；括号内为本地联调实测证据（`docs/checks/`）。「命令」列统一在 edge 容器内执行，请求走容器网络，不依赖宿主机 DNS。

变量：`H` 为站点域名（`.env` 的 `SITE_DOMAIN`），`E` 为 edge 服务名。

## A. 镜像与运行时（1-5）

| # | 检查项 | 命令 | 期望 |
| --- | --- | --- | --- |
| 1 | 构建阶段用 `node:20-alpine`，构建时关闭 Next 遥测 | `docker build -t site-web:local .` | 构建成功，日志含 `NEXT_TELEMETRY_DISABLED=1`（证据 ac3 第 8 段） |
| 2 | 运行镜像主进程非 root | `docker exec site-edge-web-1 id` | `uid=1001(nextjs) gid=1001(nodejs)`（ac3） |
| 3 | 运行镜像 `Config.User` 非空 | `docker inspect --format "{{.Config.User}}" site-edge-web-1` | `nextjs` 或 `1001`，不能为空（ac3） |
| 4 | 应用目录可写、系统目录不可写 | `docker exec site-edge-web-1 sh -c "touch /app/.writecheck && touch /etc/.writecheck"` | 第一条成功，第二条 `Permission denied`（ac3） |
| 5 | 容器健康检查全部通过 | `docker compose ps` | 四个服务 `running (healthy)` |

## B. TLS 与跳转（6-9）

| # | 检查项 | 命令 | 期望 |
| --- | --- | --- | --- |
| 6 | 443 提供 TLS 1.2+ | `docker exec site-edge-edge-1 sh -c "openssl s_client -connect edge:443 -servername $H -tls1_2 </dev/null"` | 握手成功，协议 `TLSv1.2`；TLS 1.0/1.1 被拒 |
| 7 | 证书来自挂载卷 | `docker exec site-edge-edge-1 ls -l /etc/nginx/certs` | `fullchain.pem` / `privkey.pem` 存在，镜像内无证书 |
| 8 | HTTP 永久跳转 HTTPS 且保留路径与查询串 | `curl -sI -H "Host: $H" http://$E/any/path?q=1` | `301` + `Location: https://$H/any/path?q=1`（ac4） |
| 9 | 只跳一次、80 端口不直出资源 | `curl -sI -H "Host: $H" http://$E/_next/static/x.js` | 仍为 `301`，不是 `200`（ac4） |

## C. 缓存与压缩（10-17）

| # | 检查项 | 命令 | 期望 |
| --- | --- | --- | --- |
| 10 | 静态资源缓存 1 年 immutable | `curl -ksI -H "Host: $H" https://$E/_next/static/<真实文件>` | `Cache-Control: public, max-age=31536000, immutable`（ac2） |
| 11 | HTML 缓存 5 分钟 | `curl -ksI -H "Host: $H" https://$E/` | `Cache-Control: public, max-age=300, must-revalidate`（ac2） |
| 12 | 静态资源条件请求命中 304 | 带 `If-Modified-Since: <Last-Modified>` 重放第 10 项 | `304 Not Modified`，无 body（ac2） |
| 13 | `/media/` 反代对象存储并缓存 7 天 | 连续两次 `curl -ksI -H "Host: $H" https://$E/media/sample.png` | `Cache-Control: public, max-age=604800`；第二次 `X-Cache-Status: HIT`（ac2） |
| 14 | `/api/site` 反代后端且不缓存 | `curl -ks -H "Host: $H" https://$E/api/site` | JSON 含站点字段，`Cache-Control: no-store` |
| 15 | gzip 压缩生效且带 Vary | `curl -ksI -H "Host: $H" -H "Accept-Encoding: gzip" https://$E/` | `Content-Encoding: gzip`，`Vary` 含 `Accept-Encoding`（ac2） |
| 16 | brotli 压缩生效 | `curl -ksI -H "Host: $H" -H "Accept-Encoding: br" https://$E/` | `Content-Encoding: br`，`Vary` 含 `Accept-Encoding`（ac2） |
| 17 | 已压缩格式不二次压缩 | `curl -ksI -H "Host: $H" -H "Accept-Encoding: gzip, br" https://$E/media/sample.png` | 无 `Content-Encoding`（ac2） |

## D. 安全响应头（18-21）

| # | 检查项 | 命令 | 期望 |
| --- | --- | --- | --- |
| 18 | HSTS | `curl -ksI -H "Host: $H" https://$E/` | `strict-transport-security: max-age=31536000; includeSubDomains`（ac1） |
| 19 | CSP 只允许本站与对象存储 | 同上，取 `content-security-policy` | `default-src 'self'`，域名集合只有 `$H` 与 `MEDIA_HOST`，无 `unsafe-eval`、无 `*`（ac1） |
| 20 | nosniff / Referrer / Permissions | 同上 | `x-content-type-options: nosniff`、`referrer-policy: strict-origin-when-cross-origin`、`permissions-policy` 关闭 camera/microphone/geolocation（ac1） |
| 21 | 301 与 404 响应同样带安全头 | `curl -ksI -H "Host: $H" https://$E/nonexistent-page`；`curl -sI -H "Host: $H" http://$E/` | 两类响应均含 HSTS/CSP/nosniff（ac1） |

## E. 运维（22-24）

| # | 检查项 | 命令 | 期望 |
| --- | --- | --- | --- |
| 22 | 页脚备案号来自环境变量 | 改 `ICP_LICENSE` 后 `docker compose up -d web`，取首页 HTML | 页脚文本随 env 变化，镜像与仓库无真实备案号 |
| 23 | 证书续期可热加载 | 替换挂载卷证书后 `docker compose exec edge nginx -s reload` | reload 成功，旧连接不断，新连接用新证书 |
| 24 | 上游地址不写死 | 改 `BACKEND_UPSTREAM` 后重建 edge | `/api/site` 指向新上游，镜像无域名/内网地址硬编码 |
