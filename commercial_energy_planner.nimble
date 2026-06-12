# Package definition for the Commercial Energy Curtailment Planning Engine.
version       = "0.1.0"
author        = "Kingsley Onoh"
description   = "Multi-tenant commercial energy curtailment planning engine"
license       = "GPL-3.0-or-later"
srcDir        = "src"
bin           = @["main"]

requires "nim >= 2.0.0"
requires "mummy >= 0.4.0"
requires "jsony >= 1.1.5"
requires "uuids >= 0.1.11"
requires "db_connector >= 0.1.0"

task dev, "Run the web process locally":
  exec "nim c -r src/main.nim"

task build, "Compile the web/worker binary":
  exec "nim c -d:release src/main.nim"

task migrate, "Run idempotent SQL migrations":
  exec "nim c -r src/db/migrations.nim"

task release_migrate, "Run production release migrations before web/worker start":
  exec "nim c -d:release -r src/db/migrations.nim"

task setup, "Run migrations and first-run seed":
  exec "nim c -r src/setup.nim"

task test, "Run unit, integration, and static foundation checks":
  exec "bash tests/run_tests.sh all"
