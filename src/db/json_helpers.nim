import std/json

proc parseJsonOrEmpty*(value: string): JsonNode =
  if value.len == 0: newJObject() else: parseJson(value)
