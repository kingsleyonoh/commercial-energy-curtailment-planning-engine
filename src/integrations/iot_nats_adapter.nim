import std/json
import ../config

type
  IntegrationHealth* = object
    integration*: string
    status*: string
    degraded*: bool
    message*: string
    fixtureCount*: int

proc iotHealth*(cfg: AppConfig; recordedFixtures: openArray[JsonNode]): IntegrationHealth =
  ## Health is intentionally local/fixture based here: the optional NATS subscriber is disabled by
  ## default and must never block CSV/API planning paths when unavailable.
  if not cfg.features.iotEnabled:
    return IntegrationHealth(integration: "iot_sensor_data_aggregator", status: "disabled",
      degraded: true, message: "IOT_ENABLED=false; using CSV/API/manual sources and recorded fixtures only",
      fixtureCount: recordedFixtures.len)
  if recordedFixtures.len == 0:
    return IntegrationHealth(integration: "iot_sensor_data_aggregator", status: "degraded",
      degraded: true, message: "IoT enabled but no recorded fixtures are available for local verification",
      fixtureCount: 0)
  IntegrationHealth(integration: "iot_sensor_data_aggregator", status: "degraded",
    degraded: true, message: "IoT NATS adapter is fixture-backed until a local NATS subscription is configured",
    fixtureCount: recordedFixtures.len)
