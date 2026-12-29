import std/[locks, strutils, uri]
import db_connector/db_postgres
import ../config

type
  DbPoolState* = enum
    dpsStopped, dpsStarted

  DbPool* = ref object
    databaseUrl*: string
    maxConnections*: int
    state*: DbPoolState
    lock: Lock

proc connInfoValue(value: string): string =
  value.replace("\\", "\\\\").replace("'", "\\'")

proc postgresConnInfo*(databaseUrl: string): string =
  if databaseUrl.startsWith("postgres://") or databaseUrl.startsWith("postgresql://"):
    let parsed = parseUri(databaseUrl)
    let dbName = parsed.path.strip(chars = {'/'})
    if parsed.hostname.len == 0 or dbName.len == 0:
      raise newException(ValueError, "DATABASE_URL must include host and database name")
    result = "host='" & connInfoValue(parsed.hostname) & "' dbname='" & connInfoValue(dbName) & "'"
    if parsed.port.len > 0: result.add(" port='" & connInfoValue(parsed.port) & "'")
    if parsed.username.len > 0: result.add(" user='" & connInfoValue(decodeUrl(parsed.username)) & "'")
    if parsed.password.len > 0: result.add(" password='" & connInfoValue(decodeUrl(parsed.password)) & "'")
    if not parsed.query.contains("connect_timeout="):
      result.add(" connect_timeout='10'")
  else:
    result = databaseUrl

proc openPostgres*(databaseUrl: string): DbConn =
  open("", "", "", postgresConnInfo(databaseUrl))

proc newDbPool*(cfg: AppConfig): DbPool =
  if cfg.databaseUrl.len == 0:
    raise newException(ValueError, "DATABASE_URL is required")
  if cfg.dbPoolSize < 1:
    raise newException(ValueError, "DB_POOL_SIZE must be at least 1")
  new(result)
  result.databaseUrl = cfg.databaseUrl
  result.maxConnections = cfg.dbPoolSize
  result.state = dpsStopped
  initLock(result.lock)

proc start*(pool: DbPool) =
  withLock pool.lock:
    pool.state = dpsStarted

proc stop*(pool: DbPool) =
  withLock pool.lock:
    pool.state = dpsStopped

proc requireStarted*(pool: DbPool) =
  if pool.isNil or pool.state != dpsStarted:
    raise newException(ValueError, "database pool must be started before use")

proc openConnection*(pool: DbPool): DbConn =
  requireStarted(pool)
  openPostgres(pool.databaseUrl)

proc close*(pool: DbPool) =
  if not pool.isNil:
    pool.stop()
    deinitLock(pool.lock)
