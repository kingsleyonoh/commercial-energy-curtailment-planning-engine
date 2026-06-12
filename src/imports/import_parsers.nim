import std/[json, sequtils, strutils]

proc splitCsvLine(line: string): seq[string] =
  for part in line.split(','):
    result.add(part.strip)

proc parseCsv(content: string): seq[JsonNode] =
  let lines = content.splitLines.filterIt(it.strip.len > 0)
  if lines.len < 2: return @[]
  let headers = splitCsvLine(lines[0])
  for rowIndex in 1 ..< lines.len:
    let values = splitCsvLine(lines[rowIndex])
    var row = newJObject()
    for colIndex, header in headers:
      if colIndex < values.len: row[header] = %values[colIndex]
    row["_row"] = %rowIndex
    result.add(row)

proc parseImportPayload*(body: JsonNode): seq[JsonNode] =
  if body.isNil: return @[]
  if body.hasKey("rows") and body["rows"].kind == JArray:
    for row in body["rows"]: result.add(row)
    return
  if body.hasKey("content"):
    if body{"format"}.getStr == "json":
      let parsed = parseJson(body{"content"}.getStr)
      if parsed.kind == JArray:
        for row in parsed: result.add(row)
      elif parsed.kind == JObject and parsed.hasKey("rows"):
        for row in parsed["rows"]: result.add(row)
    else:
      result = parseCsv(body{"content"}.getStr)
