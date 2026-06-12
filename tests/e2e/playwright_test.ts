import { createRequire } from 'node:module';

const requireFromPlaywrightCli = createRequire(process.argv[1]);
const playwrightTest = requireFromPlaywrightCli('playwright/test');

export const test = playwrightTest.test;
export const expect = playwrightTest.expect;
