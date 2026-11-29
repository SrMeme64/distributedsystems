FROM node:22-alpine AS web-build

WORKDIR /web
COPY package.json package-lock.json ./
RUN npm ci
COPY telemetry.js ./
RUN npm run build

FROM nginxinc/nginx-unprivileged:1.28-alpine

LABEL org.opencontainers.image.source="https://github.com/SrMeme64/distributedsystems"
LABEL org.opencontainers.image.description="Distributed Store web frontend"

USER root
RUN apk upgrade --no-cache \
    && apk del nginx-module-geoip nginx-module-image-filter nginx-module-njs nginx-module-xslt \
    && sed -i 's/^nginx=.*/nginx/' /etc/apk/world \
    && apk add --no-cache --upgrade nginx
USER 101

COPY nginx.k8s.conf /etc/nginx/conf.d/default.conf
COPY site1/ /usr/share/nginx/html/
COPY catalog.js /usr/share/nginx/html/catalog.js
COPY catalog.css /usr/share/nginx/html/catalog.css
COPY --from=web-build /web/dist/telemetry.js /usr/share/nginx/html/telemetry.js

EXPOSE 8080
