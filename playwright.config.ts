export default {
  testDir: 'tests/e2e',
  timeout: 120_000,
  workers: 1,
  webServer: {
    command: 'bash -lc "BATCH018_E2E_DETACHED=1 bash tests/start_batch018_e2e_stack.sh"',
    url: 'http://127.0.0.1:8080/health',
    reuseExistingServer: true,
    timeout: 180_000
  },
  use: {
    trace: 'on-first-retry'
  }
};
