#!/usr/bin/env bash
set -euo pipefail

node <<'NODE'
const fs = require('fs');

const progressPath = 'docs/progress.md';
const prdPath = 'docs/commercial-energy-curtailment-planning-engine_prd.md';
const errors = [];

if (!fs.existsSync(progressPath)) errors.push('docs/progress.md is missing');
if (!fs.existsSync(prdPath)) errors.push('PRD file is missing at docs/commercial-energy-curtailment-planning-engine_prd.md');

if (errors.length > 0) {
  console.error('PRD validation sweep failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}

const progress = fs.readFileSync(progressPath, 'utf8');
const prd = fs.readFileSync(prdPath, 'utf8');

const requiredProgressSections = [
  '## ⛔ Invariants',
  '## ⛔ What NOT to Build',
  '## PRD Section Map',
  '## Phase 0: Project Foundation',
  '## PRD CROSS-CHECK',
];
for (const section of requiredProgressSections) {
  if (!progress.includes(section)) errors.push(`progress.md missing required section: ${section}`);
}

const requiredPrdSections = [
  '## 2. Architecture Principles',
  '## 2b. Coverage Matrices',
  '## 3. Tech Stack',
  '## 4. Database Schema',
  '## 5. Module Specifications',
  '## 8b. API Endpoints',
  '## 11. Onboarding / Setup Process',
  '## 12. What NOT to Build',
  '## 13. Build Phases',
  '## 14. Environment Variables',
  '## 15. Success Criteria',
];
for (const section of requiredPrdSections) {
  if (!prd.includes(section)) errors.push(`PRD missing required section: ${section}`);
}

if (!progress.includes('Phase 0: Project Foundation support — run PRD validation sweep')) {
  errors.push('progress.md missing Batch 003 PRD validation support item');
}

const progressLines = progress.split(/\r?\n/);
const checkboxLines = progressLines.filter((line) => /^- \[[ x]\]/.test(line));
if (checkboxLines.length === 0) errors.push('progress.md has no checkbox work items');

const knownTags = new Set(['SETUP', 'DATA', 'API', 'JOB', 'INTEGRATION', 'UI', 'AUDIT', 'FIX', 'BUG', 'REFACTOR', 'FEATURE']);
let prdDerived = 0;
let runtimeSupport = 0;
progressLines.forEach((line, lineIndex) => {
  const lineNumber = lineIndex + 1;
  if (!/^- \[[ x]\]/.test(line)) return;
  const tagMatch = line.match(/^- \[[ x]\] \[([A-Z-]+)\] /);
  if (!tagMatch) {
    errors.push(`malformed checkbox tag at line ${lineNumber}: ${line}`);
    return;
  }
  const tag = tagMatch[1];
  if (!knownTags.has(tag)) errors.push(`unknown progress tag at line ${lineNumber}: ${tag}`);
  if (line.includes('— PRD N/A')) {
    if (!['FIX', 'BUG', 'REFACTOR', 'FEATURE'].includes(tag)) {
      errors.push(`PRD N/A item must be runtime/support tagged at line ${lineNumber}: ${line}`);
    }
    runtimeSupport += 1;
  } else if (/— PRD §/.test(line)) {
    prdDerived += 1;
  } else {
    errors.push(`checkbox missing PRD reference at line ${lineNumber}: ${line}`);
  }
});
if (prdDerived === 0) errors.push('progress.md has no PRD-derived items');

const headingSections = new Set();
for (const match of prd.matchAll(/^##+\s+([0-9]+[A-Za-z]?(?:\.[0-9]+)?|[0-9]+\.T)\b/gm)) {
  headingSections.add(match[1]);
}
for (const match of prd.matchAll(/^###\s+([0-9]+\.[0-9]+|[0-9]+\.T)\b/gm)) {
  headingSections.add(match[1]);
}
progressLines.forEach((line, lineIndex) => {
  const lineNumber = lineIndex + 1;
  if (!/^- \[[ x]\]/.test(line) || line.includes('PRD N/A')) return;
  const refsMatch = line.match(/— PRD §([^\n]+)$/);
  if (!refsMatch) return;
  const refsText = refsMatch[1].split(' ')[0];
  refsText.split(/[\/,]/).map((ref) => ref.trim().replace(/^§/, '')).filter(Boolean).forEach((rawRef) => {
    if (rawRef.includes('-')) {
      const [start, end] = rawRef.split('-', 2).map((part) => part.replace(/^§/, ''));
      if (!headingSections.has(start) || !headingSections.has(end)) {
        errors.push(`progress line ${lineNumber} references PRD range with missing endpoint: §${rawRef}`);
      }
    } else if (!headingSections.has(rawRef)) {
      errors.push(`progress line ${lineNumber} references missing PRD section: §${rawRef}`);
    }
  });
});

const progressLower = progress.toLowerCase();
const prdLower = prd.toLowerCase();
const invariantPhrases = [
  'Tenant-scoped by default',
  'Physical feasibility',
  'Forecast uncertainty',
  'Every decision is replayable',
  'Standalone',
];
for (const phrase of invariantPhrases) {
  if (!progressLower.includes(phrase.toLowerCase())) errors.push(`progress invariants missing phrase: ${phrase}`);
  if (!prdLower.includes(phrase.toLowerCase())) errors.push(`PRD architecture principles missing phrase: ${phrase}`);
}

const whatNotItems = [
  'Direct equipment control / SCADA commands',
  'Utility bill payment or procurement',
  'Demand-response market enrollment',
  'Weather-provider marketplace',
  'Native mobile apps',
  'Carbon-credit accounting',
  'Real-time sub-second optimization',
  'Full ML model training platform',
  'Multi-site portfolio optimizer',
];
for (const item of whatNotItems) {
  if (!progressLower.includes(item.toLowerCase())) errors.push(`progress What NOT banner missing: ${item}`);
  if (!prdLower.includes(item.toLowerCase())) errors.push(`PRD What NOT section missing: ${item}`);
}

const phase0Match = progress.match(/## Phase 0: Project Foundation(?<body>[\s\S]*?)(?:\n## Phase 1:|$)/);
if (!phase0Match) {
  errors.push('progress.md missing Phase 0 body');
}

if (!progress.includes('PRD features:') || !progress.includes('progress.md:')) {
  errors.push('progress.md PRD CROSS-CHECK summary missing feature/progress counts');
}

if (errors.length > 0) {
  console.error('PRD validation sweep failed:');
  for (const error of errors) console.error(`- ${error}`);
  process.exit(1);
}

console.log(`PRD validation sweep passed: ${prdDerived} PRD-derived items, ${runtimeSupport} runtime-support items, ${checkboxLines.length} total checkboxes`);
NODE
