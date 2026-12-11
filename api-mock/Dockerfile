FROM node:20-alpine
WORKDIR /app
COPY server.js ./
RUN addgroup -g 1001 -S nodejs && adduser -S -u 1001 -G nodejs apiuser
USER apiuser
EXPOSE 8000
HEALTHCHECK --interval=10s --timeout=3s --retries=3 CMD wget -qO- http://$(hostname):8000/healthz || exit 1
CMD ["node", "server.js"]
