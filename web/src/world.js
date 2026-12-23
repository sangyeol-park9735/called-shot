// SIMULATION. An Ethereum virtual machine inside this page, holding a play token, a play pool and the real vault bytecode.
import { createVM } from '@ethereumjs/vm';
import { createBlock } from '@ethereumjs/block';
import { createCustomCommon, Mainnet, Hardfork } from '@ethereumjs/common';
import { createAddressFromString, hexToBytes, bytesToHex } from '@ethereumjs/util';
import { decodeErrorResult, decodeFunctionResult, encodeAbiParameters, encodeFunctionData, decodeEventLog, parseEther } from 'viem';
import { generatePrivateKey, privateKeyToAccount } from 'viem/accounts';
import artifacts from './artifacts.json' with { type: 'json' };
import { cover, saltFrom, saltRequest } from './call.js';

export const CHAIN_ID = 9797; // belongs to no public network
export const LIMIT = parseEther('5000000');
export const ALLOCATION = parseEther('40000000');
export const DAY = 86400;
const MARKET = '0x00000000000000000000000000000000000ca7a1';
export const HOLDER = '0x0000000000000000000000000000000000004a11';

export async function makeWorld({ now = 1_798_761_600, key = generatePrivateKey() } = {}) {
  const common = createCustomCommon({ chainId: CHAIN_ID }, Mainnet, { hardfork: Hardfork.Cancun });
  const vm = await createVM({ common });
  const account = privateKeyToAccount(key);
  const w = { now, creator: account.address, start: now + DAY };

  async function run({ from, to, data }) {
    const block = createBlock({ header: { timestamp: BigInt(w.now), number: 1n, gasLimit: 100_000_000n } }, { common });
    const r = await vm.evm.runCall({ caller: createAddressFromString(from), origin: createAddressFromString(from), to: to && createAddressFromString(to), data: hexToBytes(data), gasLimit: 60_000_000n, block });
    const out = bytesToHex(r.execResult.returnValue);
    if (r.execResult.exceptionError) {
      let name = r.execResult.exceptionError.error;
      try { const e = decodeErrorResult({ abi: artifacts.CalledShot.abi, data: out }); name = e.errorName === 'Error' ? e.args[0] : e.errorName; } catch { /* plain revert */ }
      throw Object.assign(new Error(name), { reverted: true });
    }
    return { out, created: r.createdAddress?.toString(), logs: r.execResult.logs ?? [], gas: r.execResult.executionGasUsed };
  }
  const at = (name, address) => ({
    read: async (functionName, args = []) => { const abi = artifacts[name].abi; return decodeFunctionResult({ abi, functionName, data: (await run({ from: HOLDER, to: address, data: encodeFunctionData({ abi, functionName, args }) })).out }); },
    write: async (from, functionName, args = []) => {
      const abi = artifacts[name].abi;
      const r = await run({ from, to: address, data: encodeFunctionData({ abi, functionName, args }) });
      const events = r.logs.flatMap(([, topics, data]) => { try { return [decodeEventLog({ abi, topics: topics.map((t) => bytesToHex(t)), data: bytesToHex(data) })]; } catch { return []; } });
      return { events, gas: r.gas };
    },
  });

  const args = encodeAbiParameters([{ type: 'address' }, { type: 'uint64' }, { type: 'uint256' }, { type: 'uint256' }], [account.address, BigInt(w.start), LIMIT, ALLOCATION]);
  const { created } = await run({ from: MARKET, data: artifacts.DemoWorld.bytecode + args.slice(2) });
  const world = at('DemoWorld', created);
  const [vaultAt, tokenAt, bnbAt, poolAt] = [await world.read('vault'), await world.read('token'), await world.read('bnb'), await world.read('pool')];
  const vault = at('CalledShot', vaultAt), token = at('DemoToken', tokenAt), bnb = at('DemoToken', bnbAt), pool = at('DemoPool', poolAt);

  Object.assign(w, {
    vaultAt, vault, token, bnb, pool,
    salt: async (round) => saltFrom(await account.signTypedData(saltRequest({ chainId: CHAIN_ID, vault: vaultAt, round }))),
    /** Works out the cover on the creator's side and sends only that. */
    async call(round, amount) {
      const c = cover({ chainId: CHAIN_ID, vault: vaultAt, round, amount, salt: await w.salt(round) });
      await vault.write(account.address, 'call', [BigInt(round), [c]]);
      return c;
    },
    shoot: async (round, amount, min = 0n) => vault.write(account.address, 'shoot', [amount, await w.salt(round), min]),
    burnMissed: () => vault.write(HOLDER, 'burnMissed'),
    worth: (amount) => (amount ? pool.read('quote', [amount, tokenAt, bnbAt]) : 0n),
    async marketSells(amount) {
      await token.write(MARKET, 'approve', [poolAt, amount]);
      await pool.write(MARKET, 'swapExactTokensForTokensSupportingFeeOnTransferTokens', [amount, 0n, [tokenAt, bnbAt], MARKET, BigInt(w.now)]);
    },
    goTo: (t) => { if (t < w.now) throw new Error('time only runs forward'); w.now = t; },
    roundStart: (r) => w.start + r * 7 * DAY,
    windowOpen: (r) => w.start + r * 7 * DAY + 6 * DAY + 3600,
  });
  return w;
}
