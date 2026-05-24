FROM nimlang/nim:2.2.0-alpine AS build
WORKDIR /app
RUN apk add --no-cache git openssl-dev pcre-dev postgresql-dev duckdb-dev
COPY commercial_energy_planner.nimble ./
RUN nimble install -d -y || true
COPY . .
RUN nimble build -d:release

FROM alpine:3.20
WORKDIR /app
RUN apk add --no-cache libpq openssl pcre duckdb
COPY --from=build /app/bin/commercial_energy_planner /app/commercial_energy_planner
COPY migrations ./migrations
ENV APP_ENV=production APP_MODE=web PORT=8080
EXPOSE 8080
CMD ["/app/commercial_energy_planner"]
