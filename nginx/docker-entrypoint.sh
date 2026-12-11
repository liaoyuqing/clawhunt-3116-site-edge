#!/bin/sh
set -eu
: "${SITE_DOMAIN:=site.example.test}"
: "${MEDIA_HOST:=media.example.test}"
: "${BACKEND_UPSTREAM:=backend:8000}"
export SITE_DOMAIN MEDIA_HOST BACKEND_UPSTREAM
mkdir -p /var/cache/nginx/media /etc/nginx/snippets /etc/nginx/conf.d
# 安全头里的 CSP 需要站点域名与对象存储域名，和 vhost 一起渲染，避免把 ${...} 原样发出去。
envsubst '${SITE_DOMAIN} ${MEDIA_HOST} ${BACKEND_UPSTREAM}' \
  < /etc/nginx/templates/security-headers.conf.template \
  > /etc/nginx/snippets/security-headers.conf
envsubst '${SITE_DOMAIN} ${MEDIA_HOST} ${BACKEND_UPSTREAM}' \
  < /etc/nginx/templates/site.conf.template \
  > /etc/nginx/conf.d/default.conf
exec "$@"
