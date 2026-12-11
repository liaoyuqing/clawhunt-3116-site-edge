# 边缘节点镜像：alpine 官方源的 nginx + brotli 动态模块。
FROM alpine:3.20

RUN apk add --no-cache \
      nginx \
      nginx-mod-http-brotli \
      gettext \
      curl \
      openssl \
      tzdata \
 && mkdir -p /var/cache/nginx/media /etc/nginx/certs /srv/next-static /etc/nginx/templates \
 && chown -R nginx:nginx /var/cache/nginx \
 && ln -sf /dev/stdout /var/log/nginx/access.log \
 && ln -sf /dev/stderr /var/log/nginx/error.log

COPY nginx/nginx.conf /etc/nginx/nginx.conf
COPY nginx/templates/security-headers.conf.template /etc/nginx/templates/security-headers.conf.template
COPY nginx/conf.d/site.conf.template /etc/nginx/templates/site.conf.template
COPY nginx/conf.d/objectstore.conf /etc/nginx/objectstore.conf
COPY nginx/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 755 /usr/local/bin/docker-entrypoint.sh

EXPOSE 80 443 9000
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
