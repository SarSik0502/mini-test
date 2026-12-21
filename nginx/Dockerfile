FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    nginx libnginx-mod-http-lua libnginx-mod-http-modsecurity curl \
    && rm -rf /var/lib/apt/lists/* /etc/nginx/sites-enabled/default
COPY nginx/nginx.conf /etc/nginx/nginx.conf
COPY nginx/waf.conf nginx/limit.lua /etc/nginx/
COPY frontend/ /usr/share/nginx/html/
CMD ["nginx", "-g", "daemon off;"]
# Bundle local assets so one screen uses one request from the WAF budget.
COPY nginx/bundle.sh /tmp/bundle.sh
RUN sh /tmp/bundle.sh
