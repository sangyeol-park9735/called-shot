import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseEther } from 'viem';
import { generatePrivateKey } from 'viem/accounts';
import { makeWorld, LIMIT, ALLOCATION, HOLDER } from '../src/world.js';
import { cover } from '../src/call.js';

test('the cover worked out on the page equals the one the contract works out', async () => {
  const w = await makeWorld();
  const salt = await w.salt(0);
  const amount = parseEther('1234567');
  assert.equal(cover({ chainId: 9797, vault: w.vaultAt, round: 0, amount, salt }), await w.vault.read('coverFor', [0n, amount, salt]));
});
test('the salt can be rebuilt from the same wallet, and only for that round', async () => {
  const key = generatePrivateKey();
  const a = await makeWorld({ key }), b = await makeWorld({ key });
  assert.equal(await a.salt(3), await b.salt(3));
  assert.notEqual(await a.salt(3), await a.salt(4));
});
test('a full round in the page: call, wait, shoot, and a silence that burns', async () => {
  const w = await makeWorld();
  const amount = parseEther('3000000');
  await w.call(0, amount);
  w.goTo(w.windowOpen(0));
  await assert.rejects(w.shoot(0, amount + 1n), /CallDoesNotMatch/);
  const want = await w.worth(amount);
  const { events } = await w.shoot(0, amount);
  const shot = events.find((e) => e.eventName === 'Shot').args;
  assert.equal(shot.sold, amount);
  assert.equal(shot.received, want);
  w.goTo(w.roundStart(2));
  await w.burnMissed();
  assert.equal(await w.vault.read('balance'), ALLOCATION - amount - LIMIT);
});
test('what a holder can read before the shot does not contain the number', async () => {
  const w = await makeWorld();
  const amount = parseEther('4321000');
  const c = await w.call(0, amount);
  assert.equal(await w.vault.read('callOf', [0n]), c);
  assert.ok(!c.includes(amount.toString(16)));
  await assert.rejects(w.vault.write(HOLDER, 'shoot', [amount, await w.salt(0), 0n]), /NotCreator/);
});
