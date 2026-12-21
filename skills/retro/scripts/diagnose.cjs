const fs = require('node:fs');
const args = process.argv.slice(2);
let source, output;
for (let i = 0; i < args.length; i += 2) {
  if (args[i] === '--source' && args[i+1] && !source) source = args[i+1];
  else if (args[i] === '--output' && args[i+1] && !output) output = args[i+1];
  else { console.error(JSON.stringify({error: 'invalid_arguments'})); process.exit(1); }
}
if (!source) { console.error(JSON.stringify({error: 'invalid_arguments'})); process.exit(1); }
try {
  if (output && require('node:path').resolve(source) === require('node:path').resolve(output)) throw new Error('same');
  const lines = fs.readFileSync(source, 'utf8').split(/\r?\n/).filter(x => x.trim());
  let valid = 0, invalid = 0;
  for (const line of lines) { try { JSON.parse(line); valid++; } catch { invalid++; } }
  const result = JSON.stringify({records: lines.length, valid_json: valid, invalid_json: invalid});
  if (output) fs.writeFileSync(output, result + '\n', {flag: 'wx'});
  console.log(result);
} catch { console.error(JSON.stringify({error: 'diagnostic_failed'})); process.exit(1); }
