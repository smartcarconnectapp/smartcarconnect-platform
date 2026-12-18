FROM node:22-bookworm-slim AS build
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends openssl ca-certificates && rm -rf /var/lib/apt/lists/*
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY apps/api/package.json apps/api/package-lock.json apps/api/
RUN npm --prefix apps/api ci --no-audit --no-fund
COPY apps/api/src apps/api/src
COPY apps/api/tsconfig.json apps/api/tsconfig.json
RUN npm --prefix apps/api run build && npm --prefix apps/api prune --omit=dev

FROM postgres:17-bookworm
COPY --from=build /usr/local/bin/node /usr/local/bin/node
COPY --from=build /app /app
WORKDIR /app
COPY prisma.config.ts ./
COPY prisma prisma
COPY scripts/a01-auth-provider-boundary.sql scripts/a01-auth-provider-boundary.sql
COPY qualification/b02 qualification/b02
COPY qualification/b03 qualification/b03
COPY qualification/b09/usb-phone-fixture.mjs qualification/b09/usb-phone-fixture.mjs
COPY qualification/b09/online-field qualification/b09/online-field
ENV PORT=10000
USER postgres
ENTRYPOINT ["/bin/bash","/app/qualification/b09/online-field/start.sh"]
