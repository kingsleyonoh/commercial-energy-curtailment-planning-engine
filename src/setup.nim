import std/[strformat]
import config
import db/migrations
import db/[db_pool, repositories]

proc runSetup*(cfg: AppConfig) =
  requireProductionSecrets(cfg)
  let count = runMigrations(cfg)
  echo fmt"migrations applied: {count}"
  let pool = newDbPool(cfg)
  pool.start()
  defer: pool.close()
  let seed = runFirstSetupSeed(pool, cfg)
  if seed.initialized:
    echo "🚀 First-run setup complete!"
    echo fmt"🏢 Tenant: {seed.tenant.name}"
    echo fmt"📍 Site: {seed.site.name}"
    echo fmt"💷 Starter tariff: {seed.starterTariffId}"
    echo fmt"🔑 Your API Key: {seed.apiKey}"
    echo "   Use this in the X-API-Key header for API requests."
  else:
    echo "Already initialized"

when isMainModule:
  runSetup(loadConfig())
