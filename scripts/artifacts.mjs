// Copies ABI and bytecode from Foundry's output into the demo, so the page runs exactly what the tests ran.
import { readFile, writeFile } from 'node:fs/promises';
const root = new URL('..', import.meta.url);
const pick = async (file, name) => {
  const a = JSON.parse(await readFile(new URL(`out/${file}/${name}.json`, root), 'utf8'));
  return { abi: a.abi, bytecode: a.bytecode.object };
};
const out = {
  CalledShot: await pick('CalledShot.sol', 'CalledShot'),
  DemoWorld: await pick('DemoMarket.sol', 'DemoWorld'),
  DemoToken: await pick('DemoMarket.sol', 'DemoToken'),
  DemoPool: await pick('DemoMarket.sol', 'DemoPool'),
};
await writeFile(new URL('web/src/artifacts.json', root), JSON.stringify(out));
console.log(Object.entries(out).map(([k, v]) => `${k} ${(v.bytecode.length - 2) / 2} bytes`).join(', '));
