# Anlege-Job (Deno). Bauen aus dem Repository:  docker build -f jobs/anlegen/Dockerfile .
FROM denoland/deno:alpine-2.9.5
WORKDIR /app
COPY supabase/functions/_shared supabase/functions/_shared
COPY jobs/anlegen jobs/anlegen
WORKDIR /app/jobs/anlegen
RUN deno cache --frozen main.ts
USER deno
CMD ["deno", "run", "--allow-net", "--allow-env", "--allow-read", "--cached-only", "main.ts"]
