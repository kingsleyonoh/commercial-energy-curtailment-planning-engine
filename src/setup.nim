import std/[strformat]
import config
import db/migrations

proc runSetup*(cfg: AppConfig) =
  let count = runMigrations(cfg)
  echo fmt"migrations applied: {count}"
  echo "First-run seed will create tenant/site/admin/tariff once Phase 1 schema is present."

when isMainModule:
  runSetup(loadConfig())
