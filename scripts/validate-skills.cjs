const fs = require('node:fs');
const path = require('node:path');
const {validateSkill} = require('../skills/skill-creator/scripts/validate_skill.cjs');
const root = path.resolve(__dirname, '../skills');
const target = process.argv[2] ? path.resolve(process.argv[2]) : path.join(root, 'retro');
try {
  const result = validateSkill(target);
  if (!result.valid) throw new Error(result.message);
  const deps = JSON.parse(fs.readFileSync(path.join(target, 'dependencies.json'), 'utf8'));
  if (!Array.isArray(deps.required) || !Array.isArray(deps.recommended)) throw new Error('Invalid dependency manifest');
  for (const name of deps.required) {
    if (typeof name !== 'string' || !/^[a-z0-9-]+$/.test(name) || !fs.existsSync(path.join(root, name, 'SKILL.md'))) throw new Error('Required dependency unavailable: ' + name);
  }
  console.log('Skill and required dependencies valid');
} catch (e) { console.error('Validation failed: ' + e.message); process.exitCode = 1; }
