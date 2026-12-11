FROM node:24-alpine AS base

# tini forwards SIGTERM to Node so pods stop promptly during rolling updates
RUN apk add --no-cache tini

WORKDIR /app/adminService

COPY adminService/package*.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY adminService/. ./
# multer stages uploads here before they are sent to S3; it must be writable by the non-root user
RUN mkdir -p tmp-uploads && chown node:node tmp-uploads

ENV NODE_ENV=production
EXPOSE 3003

USER node
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "index.js"]