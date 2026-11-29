FROM node:22-alpine AS dependencies

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --omit=dev

FROM node:22-alpine

LABEL org.opencontainers.image.source="https://github.com/SrMeme64/distributedsystems"
LABEL org.opencontainers.image.description="Distributed Store API and review worker"

RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

ENV NODE_ENV=production
WORKDIR /app

COPY --from=dependencies --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json api-http-metrics.js index.js worker.js init-db.js init-db-users.js catalog-cache.js mongo-config.js redis-client.js instrumentation.js amqp.js review-queues.js review-publisher.js review-message.js ./

USER node

EXPOSE 8080

CMD ["node", "--import", "./instrumentation.js", "index.js"]