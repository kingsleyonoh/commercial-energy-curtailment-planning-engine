import std/[locks, options]
import std/db_postgres
import ../config

type
  DbPoolState* = enum
    dpsStopped, dpsStarted

  DbPool* = ref object
    databaseUrl*: string
    maxConnections*: int
    state*: DbPoolState
    lock: Lock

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
  open(pool.databaseUrl, "", "", "")

proc close*(pool: DbPool) =
  if not pool.isNil:
    pool.stop()
    deinitLock(pool.lock)
