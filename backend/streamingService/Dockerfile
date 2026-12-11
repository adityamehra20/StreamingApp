FROM node:24-alpine AS base

# tini forwards SIGTERM to Node so pods stop promptly during rolling updates
RUN apk add --no-cache tini

WORKDIR /app/streamingService

COPY streamingService/package*.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY streamingService/. ./
ENV NODE_ENV=production
EXPOSE 3002

USER node
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "index.js"]