#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');
const errors = [];
const read = (p) => fs.existsSync(p) ? fs.readFileSync(p, 'utf8') : (errors.push(`missing file: ${p}`), '');
const has = (text, needle, msg) => { if (!text.toLowerCase().includes(needle.toLowerCase())) errors.push(msg); };
const re = (text, rx, msg) => { if (!rx.test(text)) errors.push(msg); };

const main = read('src/main.nim');
for (const route of ['GET /tenants/me', 'POST /api/tenants/register', 'POST /api/auth/login', 'POST /api/sites', 'GET /api/sites', 'POST /api/assets', 'GET /api/assets']) {
  has(main, route, `main must bind reachable route: ${route}`);
}
has(main, 'mummy', 'main must use Mummy HTTP server/router, not only echo route inventory');
re(main, /serve|listen|newserver|router\./i, 'main must start an HTTP server/router for API entrypoints');

const repo = read('src/db/repositories.nim');
has(repo, 'db_postgres', 'repositories must use PostgreSQL driver');
if (/initTable\[|var\s+tenants\s*=|var\s+users\s*=|var\s+sites\s*=|var\s+assets\s*=/.test(repo)) {
  errors.push('repositories must not keep tenant/site/asset state in module-level memory tables');
}
for (const table of ['tenants', 'users', 'sites', 'assets', 'tariffs']) {
  re(repo, new RegExp(`\\b${table}\\b`, 'i'), `repository must read/write ${table}`);
}
for (const token of ['INSERT INTO tenants', 'INSERT INTO sites', 'INSERT INTO users', 'INSERT INTO assets', 'INSERT INTO tariffs', 'SELECT', 'WHERE tenant_id']) {
  has(repo, token, `PostgreSQL-backed repository token missing: ${token}`);
}
has(repo, 'crypt(', 'password storage/verification must use salted pgcrypto crypt()');
has(repo, 'gen_salt', 'password creation must use a salted pgcrypto hash');
has(repo, 'digest(', 'API key storage/lookup must use pgcrypto digest()');

const setup = read('src/setup.nim') + '\n' + repo;
has(setup, 'starter tariff', 'first-run setup must explicitly seed a starter tariff');
has(setup, 'runFirstSetupSeed', 'nimble setup must call durable setup seed');

const auth = read('src/auth/api_keys.nim') + '\n' + read('src/auth/jwt.nim');
if (/std\/\[[^\]]*random|import\s+std\/random|\brandom\b|\brand\(/i.test(auth)) errors.push('API key generation must not use std/random/rand');
if (/std\/\[[^\]]*hashes|import\s+std\/hashes|\bhash\(/i.test(auth)) errors.push('auth must not use std/hashes/hash() for API keys, JWTs, or passwords');
has(auth, 'urandom', 'API keys must come from an OS CSPRNG source such as /dev/urandom');
has(auth, 'hmac', 'JWT signing must use HMAC terminology/implementation');
has(auth, 'sha256', 'JWT/API digests must use SHA-256');
has(auth, 'constantTimeEquals', 'auth signature/key comparison must be constant-time');

const e2e = read('tests/e2e/foundation.spec.ts');
for (const route of ['/tenants/me', '/api/tenants/register', '/api/auth/login', '/api/sites', '/api/assets']) {
  has(e2e, route, `E2E spec must cover endpoint path ${route}`);
}
re(e2e, /request\.(get|post)|fetch\(/, 'E2E must exercise endpoints through HTTP request calls');

if (errors.length > 0) {
  console.error('Batch 007 validation recovery verification failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}
console.log('Batch 007 validation recovery verification passed');
NODE
