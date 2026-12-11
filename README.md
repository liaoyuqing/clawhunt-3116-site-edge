# ClawHunt 3116 · 官网生产部署（容器镜像 + Nginx HTTPS / 缓存 / 压缩）

本仓库是一次可在单机复现的生产部署示例：Next.js 站点以多阶段镜像构建、非 root 运行；Nginx 负责 HTTPS、301 跳转、gzip/brotli、静态资源长缓存、对象存储与后端反代，并统一注入安全响应头。

## 组成

| 路径 | 说明 |
| --- | --- |
| `Dockerfile` | site-web 三阶段构建（deps/builder/runner），运行阶段 `nextjs` uid=1001，`HEALTHCHECK` 探活 |
| `site-web/` | Next.js 14 最小站点（standalone 输出，页脚备案号来自环境变量） |
| `nginx/` | 边缘镜像：alpine nginx + brotli 模块，vhost 模板由 entrypoint 用 envsubst 渲染 |
| `api-mock/` | 内容后端 mock（`/api/site`、`/healthz`），仅用于本地验证反代 |
| `media/` | 对象存储 mock 的样例文件（PNG） |
| `docker-compose.yml` | web / backend / objectstore / edge 四个服务 + healthcheck + 命名卷 |
| `deploy/README.md` | 部署说明（证书挂载、备案号注入、缓存与安全头表） |
| `deploy/checklist.md` | 上线检查清单 24 项 |
| `scripts/verify-ac.ps1` | 一键取证脚本，生成 `docs/checks/3116-*.txt` |
| `docs/checks/` | 真实命令输出与断言（AC1–AC4、TLS） |

## 依赖

- Docker Engine 24+ 与 Docker Compose v2（唯一运行依赖）
- 取证脚本需要 PowerShell（Windows 自带 5.1 即可）
- 构建期默认从 `NPM_REGISTRY`（默认官方 npm 源）安装依赖，可在 `.env` 覆盖为内网镜像

## 快速开始

```bash
cp .env.example .env          # 按需修改域名、备案号、镜像源
docker compose build
docker compose up -d          # 首次会由 static-init 修正共享卷属主
docker compose ps             # 期望四个服务均为 running (healthy)
```

自签证书（仅本地验证；生产把证书文件写进同名卷或改挂载目录）：

```bash
docker run --rm -v site-edge_certs:/certs site-edge:local sh -c "openssl req -x509 -nodes -newkey rsa:2048 -days 30 -keyout /certs/privkey.pem -out /certs/fullchain.pem -subj '/CN=site.example.test' -addext 'subjectAltName=DNS:site.example.test,DNS:media.example.test'"
docker compose restart edge
```

访问：`http://<host>:8080` 会 301 到 `https://<host>:8443`（自签证书需 `-k`）。

## 验收与证据

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\verify-ac.ps1
```

脚本对运行中的 `edge`/`web` 容器执行真实请求，输出写入 `docs/checks/`：

| 文件 | 覆盖 | 关键断言（实测值） |
| --- | --- | --- |
| `3116-ac1.txt` | 首页响应头 | `hsts=True`、`csp_domain_count=2`、`nosniff=True`，404/301 同样带安全头 |
| `3116-ac2.txt` | 静态与媒体缓存、压缩 | `static_immutable_ok=True`、`html_max_age_300=True`、`media_second_cache_status=HIT`、`gzip_content_encoding=True`、`brotli_content_encoding=True`、`conditional_status=HTTP/2 304` |
| `3116-ac3.txt` | 非 root 运行 | `main_uid_non_root=True`、`app_writable=True`、`etc_writable=False` |
| `3116-ac4.txt` | HTTP→HTTPS | `is_301=True`、`keeps_path_and_query=True`、`https_direct_no_redirect=True` |
| `3116-tls.txt` | 协议版本 | `tls12_ok=True`、`tls13_ok=True`、`tls11_rejected=True`、`nginx_conf_ok=True` |

每个文件都保留 `$ 命令` 原文、原始输出与 `EXIT_CODE`，可直接复跑对比。

## 配置项

| 变量 | 默认 | 作用 |
| --- | --- | --- |
| `SITE_DOMAIN` | `site.example.test` | 站点域名，用于 server_name 与 CSP |
| `MEDIA_HOST` | `media.example.test` | 对象存储域名，用于 CSP 白名单 |
| `BACKEND_UPSTREAM` | `backend:8000` | 内容后端地址（预发/生产只换 env） |
| `ICP_LICENSE` | `京ICP备00000000号-1` | 页脚备案号 |
| `SITE_NAME` | `会员空间平台` | 站点名称 |
| `NPM_REGISTRY` | `https://registry.npmjs.org` | 构建期依赖源 |
| `HTTP_PORT` / `HTTPS_PORT` | `8080` / `8443` | 宿主机映射端口 |

## 证书与备案

- 证书只从 `certs` 卷挂载到 `/etc/nginx/certs/{fullchain,privkey}.pem`，镜像内不含任何证书；续期由证书管理侧写卷后 `docker compose exec edge nginx -s reload`。
- 备案号通过 `ICP_LICENSE` 环境变量注入页脚，不写死在代码或镜像里；本仓库不含云资源开通与备案本身。

## 说明

- 仓库内域名、邮箱、电话均为示例值，不含任何客户信息或真实密钥；所有口令类配置只从环境变量读取。
- `deploy/checklist.md` 覆盖上线前的 24 项检查（构建、证书、缓存、压缩、安全头、非 root、跳转、回滚）。
