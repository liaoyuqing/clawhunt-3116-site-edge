#!/bin/sh
# 把构建产物里的 /_next/static 同步到共享卷，nginx 从该卷只读直出静态资源。
set -eu
if [ -d /app/.next/static ] && [ -d /srv/static ]; then
  cp -R /app/.next/static/. /srv/static/
  chmod -R a+rX /srv/static
fi
exec "$@"
