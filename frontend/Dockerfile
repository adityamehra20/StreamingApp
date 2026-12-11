FROM node:24-alpine AS build

WORKDIR /app

COPY package*.json ./
RUN npm ci

COPY . .

# Defaults are same-origin paths, so one image works behind any Ingress host.
# docker-compose.yml overrides them with http://localhost:<port> URLs for local development.
ARG REACT_APP_AUTH_API_URL=/api/auth
ARG REACT_APP_STREAMING_API_URL=/api
ARG REACT_APP_STREAMING_PUBLIC_URL=/
ARG REACT_APP_ADMIN_API_URL=/api/admin
ARG REACT_APP_CHAT_API_URL=/api/chat
ARG REACT_APP_CHAT_SOCKET_URL=/

ENV REACT_APP_AUTH_API_URL=${REACT_APP_AUTH_API_URL}
ENV REACT_APP_STREAMING_API_URL=${REACT_APP_STREAMING_API_URL}
ENV REACT_APP_STREAMING_PUBLIC_URL=${REACT_APP_STREAMING_PUBLIC_URL}
ENV REACT_APP_ADMIN_API_URL=${REACT_APP_ADMIN_API_URL}
ENV REACT_APP_CHAT_API_URL=${REACT_APP_CHAT_API_URL}
ENV REACT_APP_CHAT_SOCKET_URL=${REACT_APP_CHAT_SOCKET_URL}
ENV GENERATE_SOURCEMAP=false

RUN npm run build

FROM nginx:1.30-alpine AS production
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/build /usr/share/nginx/html
EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]