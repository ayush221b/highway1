// Use the same route as the browser's local server.
import fs from 'node:fs';
import path from 'node:path';

const { places } = JSON.parse(fs.readFileSync(
  path.join(process.env.ROUTE ?? 'route_data', 'features.json'), 'utf8'));
export function at(name, offset = 0) {
  const place = places.find(p => p.name === name);
  if (!place) throw new Error(`Missing place ${name}`);
  return place.s + offset;
}
