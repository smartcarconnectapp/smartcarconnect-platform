FROM node:22-bookworm-slim AS compile
WORKDIR /work
COPY apps/api/package.json apps/api/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY apps/api/tsconfig.json ./
COPY apps/api/src ./src
RUN npm run build && npm prune --omit=dev
FROM node:22-bookworm-slim
ENV NODE_ENV=production PORT=10000
WORKDIR /app
COPY --from=compile --chown=node:node /work/package.json ./package.json
COPY --from=compile --chown=node:node /work/node_modules ./node_modules
COPY --from=compile --chown=node:node /work/dist ./dist
USER node
CMD ["node","dist/index.js"]
