FROM nginx:1.27-alpine

RUN apk add --no-cache apache2-utils curl gettext

COPY templates /etc/nginx/pipemind-templates
COPY docker-entrypoint-proxy.sh /docker-entrypoint-proxy.sh
RUN chmod +x /docker-entrypoint-proxy.sh

EXPOSE 80 443

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
    CMD curl -sf http://127.0.0.1/nginx-health || exit 1

ENTRYPOINT ["/docker-entrypoint-proxy.sh"]
