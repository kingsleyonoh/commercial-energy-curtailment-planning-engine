import std/[strutils]
import ../config

const ApiKeyPrefix* = "cep_live_"
const ApiKeyEntropyBytes = 32

proc hexByte(value: byte): string =
  toHex(int(value), 2).toLowerAscii

proc readUrandom(bytesNeeded: int): seq[byte] =
  var file: File
  if not open(file, "/dev/urandom", fmRead):
    raise newException(IOError, "OS CSPRNG /dev/urandom is required for API keys")
  defer: file.close()
  result = newSeq[byte](bytesNeeded)
  let read = file.readBytes(result, 0, bytesNeeded)
  if read != bytesNeeded:
    raise newException(IOError, "OS CSPRNG returned insufficient bytes")

proc generateApiKey*(): string =
  result = ApiKeyPrefix
  for b in readUrandom(ApiKeyEntropyBytes):
    result.add(hexByte(b))

proc looksLikeApiKey*(value: string): bool =
  value.startsWith(ApiKeyPrefix) and value.len == ApiKeyPrefix.len + ApiKeyEntropyBytes * 2

proc constantTimeEquals*(left, right: string): bool =
  var diff = left.len xor right.len
  let maxLen = max(left.len, right.len)
  for i in 0 ..< maxLen:
    let a = if i < left.len: ord(left[i]) else: 0
    let b = if i < right.len: ord(right[i]) else: 0
    diff = diff or (a xor b)
  diff == 0

proc hashApiKey*(apiKey: string; cfg: AppConfig): string =
  ## PostgreSQL repositories compute the stored digest with pgcrypto:
  ## encode(digest(api_key || ':' || API_KEY_PEPPER, 'sha256'), 'hex').
  ## This proc deliberately refuses local hashing so auth storage stays on a
  ## vetted SHA-256 implementation instead of std/hashes.
  if apiKey.len == 0:
    raise newException(ValueError, "api key cannot be empty")
  if cfg.apiKeyPepper.len == 0:
    raise newException(ValueError, "API_KEY_PEPPER is required")
  raise newException(ValueError, "hashApiKey uses PostgreSQL pgcrypto digest(sha256)")
