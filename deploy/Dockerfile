# Build context is the repo root. No key is ever a build argument: secrets reach containers at run time only.
FROM node:24-alpine AS site
WORKDIR /app/frontend
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci
COPY frontend ./
COPY deployments /app/deployments
COPY evidence/results.json /app/evidence/results.json
# Public values only: they end up in the page's JavaScript. Never pass an RPC URL that carries an API key.
ARG VITE_CHAIN_ID=1301
ARG VITE_RPC_URL=
RUN VITE_CHAIN_ID="$VITE_CHAIN_ID" VITE_RPC_URL="$VITE_RPC_URL" npm run build

FROM nginxinc/nginx-unprivileged:1.29-alpine AS web
ARG GIT_SHA=dev
COPY deploy/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=site /app/frontend/dist /usr/share/nginx/html
USER root
RUN printf '{"status":"ok","version":"%s"}\n' "$GIT_SHA" > /usr/share/nginx/html/health.json
USER 101
HEALTHCHECK --interval=30s --timeout=5s CMD wget -qO /dev/null http://127.0.0.1:8080/health && wget -qO /dev/null http://127.0.0.1:8080/deployments/1301.json

# One image for the agent, rule, swapper and keeper loops; compose picks the entry file.
FROM node:24-alpine AS agent
RUN npm install -g tsx@4
WORKDIR /app/agent
COPY agent/package.json agent/package-lock.json ./
RUN npm ci --omit=dev
# The agent imports frontend/src (ADR 0012); this lets those files resolve the agent's viem.
RUN ln -s /app/agent/node_modules /app/node_modules
COPY agent ./
COPY frontend/src /app/frontend/src
COPY deployments /app/deployments
COPY deploy/health.mjs deploy/scan-secrets.mjs /app/deploy/
RUN mkdir /data && chown node:node /data
USER node
HEALTHCHECK --interval=60s --timeout=15s CMD ["node", "/app/deploy/health.mjs"]
