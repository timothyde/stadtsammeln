# Web-App (SvelteKit, adapter-node). Bauen aus dem Repository, weil die Web-App das Sechseckraster
# aus supabase/functions/_shared nutzt:  docker build -f web/Dockerfile .
FROM node:24.12.0-alpine AS build
WORKDIR /app
COPY supabase/functions/_shared supabase/functions/_shared
COPY web/package.json web/package-lock.json web/
RUN cd web && npm ci
COPY web web
# Öffentliche Werte kommen erst zur Laufzeit ($env/dynamic/public), das Image hat keine.
RUN cd web && npm run build && npm prune --omit=dev

FROM node:24.12.0-alpine
WORKDIR /app
ENV NODE_ENV=production PORT=3000 HOST=0.0.0.0
COPY --from=build /app/web/build build
COPY --from=build /app/web/node_modules node_modules
COPY --from=build /app/web/package.json package.json
USER node
EXPOSE 3000
CMD ["node", "build"]
