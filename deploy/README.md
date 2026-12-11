# 官网生产部署（site-web + edge nginx）

本目录是「官网与内容服务」在客户自有云账号上的部署配置：一个多阶段构建的 Next.js 站点镜像、一个带 TLS/压缩/缓存的边缘 nginx 镜像、一份可直接起四容器的 `docker-compose.yml`，以及上线检查清单。
云资源开通、DNS 与域名备案本身不在本单范围；备案号只做页脚展示，由环境变量注入。

## 1. 组成

| 文件 | 作用 |
| --- | --- |
| `Dockerfile` | site-web 多阶段构建：`node:20-alpine` 装依赖并 `next build`，运行阶段同基础镜像、`USER nextjs`（uid 1001） |
| `docker/entrypoint.sh` | 启动前把 `/_next/static` 同步到共享卷，再 `exec node server.js` |
| `nginx/Dockerfile` | 边缘镜像：alpine 官方源 nginx + `nginx-mod-http-brotli` |
| `nginx/nginx.conf` | 主配置：gzip、brotli 模块、`proxy_cache_path`、访问日志 |
| `nginx/conf.d/site.conf.template` | 站点配置模板，启动时用 `envsubst` 渲染域名与上游 |
| `nginx/conf.d/security-headers.conf` | 五个安全响应头，所有 server/location 共用 |
| `docker-compose.yml` | web / backend / objectstore / edge 四服务与健康检查 |
| `.env.example` | 域名、上游、页脚文案等运行时变量样例 |
| `api-mock/` | 内容服务桩：`GET /api/site`、`GET /healthz`，用于无后端时可跑通 |
| `media/` | 对象存储桩的示例对象，验证 `/media/` 反代与缓存 |
| `scripts/verify-ac.sh` | 四条验收的自动取证脚本，输出到 `docs/checks/` |
| `deploy/checklist.md` | 上线前 24 项检查 |

## 2. 依赖与运行环境

- Docker Engine 24+ / Docker Desktop（compose v2）。除镜像构建需要拉取 `node:20-alpine` 与 Alpine 包外，运行时不需要 Node、nginx、openssl。
- 端口：容器内 80/443（edge）、3000（web）、8000（backend）、9000（objectstore）；示例把 80/443 映射到宿主机 8080/8443，生产由负载均衡或入口网关转发。
- 证书与私钥只从卷 `/etc/nginx/certs` 读取，镜像内不含证书。

## 3. 首次部署

```sh
cp .env.example .env
# 按环境改 SITE_DOMAIN / MEDIA_HOST / BACKEND_UPSTREAM / ICP_LICENSE

# 一次性生成自签证书（仅本地/联调；生产换成 CA 签发的 fullchain.pem + privkey.pem）
docker compose run --rm --entrypoint sh edge -c \
  "openssl req -x509 -nodes -newkey rsa:2048 -days 30 \
     -keyout /etc/nginx/certs/privkey.pem \
     -out /etc/nginx/certs/fullchain.pem \
     -subj '/CN=site.example.test' \
     -addext 'subjectAltName=DNS:site.example.test,DNS:edge'"

docker compose up -d --build
docker compose ps
```

`docker compose ps` 期望四个服务都为 `running (healthy)`；`edge` 的 healthcheck 用 `curl -ksf https://edge/` 在容器网络内探自身 443。

## 4. 证书挂载

- 卷 `certs` 挂到 edge 的 `/etc/nginx/certs`（只读），文件固定两个名字：`fullchain.pem`（含中间证书）与 `privkey.pem`（权限 600、属主 root）。
- 生产建议由证书管理进程写同名文件后 `docker compose exec edge nginx -s reload`，不重建容器；配置里 `ssl_protocols TLSv1.2 TLSv1.3`，不启用 TLS 1.0/1.1。
- 自签证书只用于联调；`docs/checks/` 里的抓包来自自签证书环境，命令统一用 `-k`。

## 5. 备案号注入

页脚备案号不写进代码或镜像：`site-web/pages/index.js` 在 `getServerSideProps` 里读 `process.env.ICP_LICENSE`，`docker-compose.yml` 把它传给 web 容器。
改号只需改 `.env` 的 `ICP_LICENSE` 后 `docker compose up -d web`，无需重新构建；`footer` 上带 `data-testid="icp"`，便于验收脚本断言。

## 6. 缓存与压缩策略

| 路径 | 处理 | 响应头 |
| --- | --- | --- |
| `/_next/static/*` | nginx `alias` 直出共享卷，带内容哈希 | `Cache-Control: public, max-age=31536000, immutable` |
| HTML（其余路径） | 反代到 web | `Cache-Control: public, max-age=300, must-revalidate` |
| `/media/*` | 反代 objectstore，`proxy_cache media_cache` 缓存 7 天 | `Cache-Control: public, max-age=604800` + `X-Cache-Status` |
| `/api/site` | 反代 `BACKEND_UPSTREAM` | `Cache-Control: no-store` |

压缩：gzip 与 brotli 同时开启（`gzip_comp_level 6`、`brotli_comp_level 5`），`Vary: Accept-Encoding`；woff2/png/jpg/mp4 不在压缩类型里，避免二次压缩膨胀。

## 7. 安全响应头

`nginx/conf.d/security-headers.conf` 统一注入，均带 `always`，301/404/5xx 也会带：

- `Strict-Transport-Security: max-age=31536000; includeSubDomains`
- `Content-Security-Policy`：`default-src 'self'`，图片/媒体/连接只额外允许对象存储域名（`MEDIA_HOST`），`frame-ancestors 'none'`，无 `unsafe-eval`
- `X-Content-Type-Options: nosniff`
- `Referrer-Policy: strict-origin-when-cross-origin`
- `Permissions-Policy: camera=(), microphone=(), geolocation=()`

## 8. 接口对接点

- `GET /api/site`：内容服务返回站点文案 JSON；nginx 透传 `Host`、`X-Forwarded-Proto`、`X-Forwarded-For`，前端同源请求，无需 CORS。
- `GET /media/*`：对象存储（OSS/S3 兼容）的只读对象；生产把 `proxy_pass` 指向对象存储内网域名或 CDN 回源地址，示例用本地 `objectstore` 容器代替。
- `GET /api/health`：site-web 自身健康检查（Next API 路由），`/healthz` 是内容服务桩的健康检查。

## 9. 本地验收

`scripts/verify-ac.sh` 在 edge 容器内执行 curl，按四条验收断言并写 `docs/checks/3116-ac{1..4}.txt`：

```sh
docker compose up -d --build
sh scripts/verify-ac.sh
```

脚本内请求用服务名 `edge` 加 `Host` 头，不依赖宿主机 DNS，也不修改 hosts。

## 10. 生产注意事项

- 该 compose 是单机示例；多副本时把 `/_next/static` 换成对象存储或每台机器各自构建，`proxy_cache` 换共享缓存。
- 生产必须替换 `objectstore` 与 `backend` 桩，并在入口网关终止或透传 TLS；本配置默认 edge 终止 TLS。
- 上线前逐项过 `deploy/checklist.md`；`docs/checks/` 的四份日志是最近一次本机实测记录，不是上线后环境的证明。
