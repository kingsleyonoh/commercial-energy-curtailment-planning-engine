FROM nimlang/nim:2.2.0 AS build
WORKDIR /app
RUN apt-get update \
  && apt-get install -y --no-install-recommends git libssl-dev libpcre2-dev libpq-dev ca-certificates \
  && rm -rf /var/lib/apt/lists/*
COPY commercial_energy_planner.nimble ./
RUN nimble install -d -y
COPY . .
RUN nim c --out:/app/bin/commercial_energy_planner src/main.nim

FROM debian:bookworm-slim
ARG DUCKDB_VERSION=v1.1.3
WORKDIR /app
RUN apt-get update \
  && apt-get install -y --no-install-recommends libpq5 openssl libpcre2-8-0 ca-certificates wget unzip libstdc++6 curl \
  && wget -O /tmp/duckdb.zip https://github.com/duckdb/duckdb/releases/download/${DUCKDB_VERSION}/duckdb_cli-linux-amd64.zip \
  && unzip /tmp/duckdb.zip -d /usr/local/bin \
  && chmod +x /usr/local/bin/duckdb \
  && rm /tmp/duckdb.zip \
  && rm -rf /var/lib/apt/lists/*
COPY --from=build /app/bin/commercial_energy_planner /app/commercial_energy_planner
COPY migrations ./migrations
ENV APP_ENV=production APP_MODE=web PORT=8080 DUCKDB_CLI_PATH=/usr/local/bin/duckdb
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 CMD curl -fsS http://127.0.0.1:8080/health/ready || exit 1
CMD ["/app/commercial_energy_planner"]
