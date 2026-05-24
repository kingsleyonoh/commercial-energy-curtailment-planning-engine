import std/[algorithm, os, strutils]
import db_connector/db_postgres
import ../config
import db_pool

type
  Migration* = object
    version*: string
    path*: string
    sql*: string

proc discoverMigrations*(dir = "migrations"): seq[Migration] =
  if not dirExists(dir):
    return @[]
  for path in walkFiles(dir / "*.sql"):
    let filename = splitFile(path).name
    let version = filename.split('_')[0]
    result.add(Migration(version: version, path: path, sql: readFile(path)))
  result.sort(proc (a, b: Migration): int = cmp(a.path, b.path))

proc validateMigration*(migration: Migration) =
  if migration.version.len == 0:
    raise newException(ValueError, "migration version missing for " & migration.path)
  if migration.sql.strip.len == 0:
    raise newException(ValueError, "migration SQL is empty for " & migration.path)

proc migrationPlan*(dir = "migrations"): seq[Migration] =
  result = discoverMigrations(dir)
  for migration in result:
    validateMigration(migration)

proc ensureMigrationLedger(db: DbConn) =
  db.exec(sql"""
    CREATE TABLE IF NOT EXISTS schema_migrations (
      version TEXT PRIMARY KEY,
      applied_at TIMESTAMPTZ NOT NULL DEFAULT now()
    )
  """)

proc migrationApplied(db: DbConn; version: string): bool =
  let applied = db.getValue(
    sql"SELECT COUNT(*) FROM schema_migrations WHERE version = ?",
    version
  )
  applied != "0"

proc applyMigration(db: DbConn; migration: Migration): bool =
  if migrationApplied(db, migration.version):
    echo "migration skipped: " & migration.path
    return false

  db.exec(sql"BEGIN")
  try:
    db.exec(sql(migration.sql))
    db.exec(
      sql"INSERT INTO schema_migrations (version) VALUES (?)",
      migration.version
    )
    db.exec(sql"COMMIT")
    echo "migration applied: " & migration.path
    result = true
  except CatchableError as exc:
    try:
      db.exec(sql"ROLLBACK")
    except CatchableError as rollbackExc:
      raise newException(
        IOError,
        "migration failed for " & migration.path & ": " & exc.msg &
          "; rollback failed: " & rollbackExc.msg
      )
    raise newException(IOError, "migration failed for " & migration.path & ": " & exc.msg)

proc runMigrations*(cfg: AppConfig; dir = "migrations"): int =
  let plan = migrationPlan(dir)
  let db = openPostgres(cfg.databaseUrl)
  try:
    ensureMigrationLedger(db)
    for migration in plan:
      if applyMigration(db, migration):
        inc result
  finally:
    db.close()

when isMainModule:
  let cfg = loadConfig()
  let count = runMigrations(cfg)
  echo "migrations applied: " & $count
