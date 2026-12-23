import './style.css';
import { parseEther } from 'viem';
import { makeWorld, LIMIT, ALLOCATION } from './world.js';

const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...kids) => { const n = Object.assign(document.createElement(tag), props); n.append(...kids.filter((k) => k != null)); return n; };
const m = (wei) => { const x = Number(wei / 10n ** 14n) / 1e4 / 1e6; return x === 0 ? '0' : `${x >= 10 ? x.toFixed(1).replace(/\.0$/, '') : x.toFixed(2).replace(/0$/, '').replace(/\.0$/, '')}M`; };
const coin = (wei) => `${(Number(wei / 10n ** 12n) / 1e6).toFixed(2)} BNB`;
const day = (t) => new Date(t * 1000).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' });
const ROUNDS = 6;
const WHY = {
  NotInWindow: 'Refused. A sale can happen only in the last day of the round.',
  AlreadyCalled: 'Refused. A call can never be replaced.',
  CallDoesNotMatch: 'Refused. That is not the number that was called.',
  OverLimit: 'Refused. That is more than one round allows.',
  TooLateToCall: 'Refused. The round has begun, so it can no longer be called.',
  'price moved': 'Refused by the price guard. The call is still good; try again.',
};

let w, s;
async function reset() {
  w = await makeWorld();
  s = { round: 0, phase: 'before', rounds: Array.from({ length: ROUNDS }, () => ({ state: 'idle' })), sold: 0n, received: 0n, burned: 0n, busy: false };
  $('log').replaceChildren(el('li', { className: 'none', textContent: 'Nothing yet. Every button above sends a transaction to the vault in this page.' }));
  await draw();
}
function say(ok, head, text) {
  $('log').querySelector('.none')?.remove();
  $('log').prepend(el('li', { className: ok ? '' : 'no' }, el('b', { textContent: head }), el('span', { textContent: text })));
}
const act = (label, work, cls = '') => el('button', { type: 'button', className: cls, textContent: label, onclick: async () => {
  if (s.busy) return;
  s.busy = true;
  document.querySelectorAll('#turn button').forEach((b) => (b.disabled = true));
  try { await work(); } catch (e) { say(false, 'No', WHY[e.message] ?? e.message); }
  s.busy = false;
  await draw();
} });

/* ---------- moves ---------- */
async function begin(called) {
  // Crossing into the next round: any unshot round before it is now final.
  w.goTo(w.roundStart(s.round) + 60);
  if (await w.vault.read('owedToFire')) {
    const { events } = await w.burnMissed();
    const burned = events.find((e) => e.eventName === 'Silence').args.burned;
    s.burned += burned;
    const prev = s.rounds[s.round - 1];
    Object.assign(prev, { state: 'burned', out: burned, fresh: true });
    say(true, 'Burned', `Round ${s.round} ended without a shot. ${m(burned)} tokens are gone. A holder sent this transaction; anyone can.`);
  }
  s.rounds[s.round].called = called;
  s.phase = 'waiting';
  if (s.round === ROUNDS) return;
}
const callIt = (amount) => async () => {
  const c = await w.call(s.round, amount);
  Object.assign(s.rounds[s.round], { state: 'called', amount, cover: c });
  say(true, 'Called', `Round ${s.round + 1} now holds ${c.slice(0, 18)}… and nothing else.`);
  await begin(true);
};
const shoot = async () => {
  const r = s.rounds[s.round];
  const { events } = await w.shoot(s.round, r.amount);
  const { sold, received } = events.find((e) => e.eventName === 'Shot').args;
  s.sold += sold; s.received += received;
  Object.assign(r, { state: sold ? 'sold' : 'kept', out: sold, fresh: true });
  say(true, sold ? 'Shot' : 'Shot, zero', sold ? `${m(sold)} tokens sold for ${coin(received)} in the same transaction that revealed the number.` : 'The call was zero. Nothing sold, nothing burned.');
  next();
};
function next() { s.round++; s.phase = s.round < ROUNDS ? 'before' : 'over'; }
const quiet = async () => { say(true, 'Silence', `Round ${s.round + 1} gets no shot. The burn becomes final when the round ends.`); s.rounds[s.round].silent = true; next(); if (s.phase === 'over') await finish(); };
async function finish() {
  w.goTo(w.roundStart(ROUNDS) + 60);
  if (!(await w.vault.read('owedToFire'))) return;
  const { events } = await w.burnMissed();
  const burned = events.find((e) => e.eventName === 'Silence').args.burned;
  s.burned += burned;
  Object.assign(s.rounds[ROUNDS - 1], { state: 'burned', out: burned, fresh: true });
  say(true, 'Burned', `${m(burned)} tokens are gone.`);
}

/* ---------- drawing ---------- */
async function draw() {
  const held = await w.vault.read('balance');
  $('clock').textContent = s.phase === 'over' ? 'Six rounds played' : `${day(w.now)}. ${{ before: `Round ${s.round + 1} is open for its call`, waiting: `Round ${s.round + 1} is under way`, window: `Round ${s.round + 1}, shooting window` }[s.phase]}`;
  $('rounds').replaceChildren(...s.rounds.map((r, i) => {
    const text = { idle: ['', i === s.round ? 'to be called' : ''], called: ['?', 'called, hidden'], none: ['–', 'no call'], sold: [m(r.out ?? 0n), 'sold'], kept: ['0', 'sold, by choice'], burned: [m(r.out ?? 0n), 'burned'] }[r.state];
    const foot = r.silent && r.state !== 'burned' ? 'silent, will burn' : text[1];
    const li = el('li', { className: `round ${r.state}${i === s.round ? ' here' : ''}${r.fresh ? ' fresh' : ''}` }, el('span', { textContent: `Round ${i + 1}` }), el('b', { textContent: text[0] }), el('span', { textContent: foot }));
    r.fresh = false;
    return li;
  }));
  const totals = [['In the vault', m(held)], ['Limit per round', m(LIMIT)], ['Sold as called', m(s.sold)], ['Burned by silence', m(s.burned)], ['Creator received', coin(s.received)]];
  $('totals').replaceChildren(...totals.map(([k, v]) => el('div', {}, el('dt', { textContent: k }), el('dd', { textContent: v }))));
  $('turn').replaceChildren(...(await turn(held)));
  const r = s.rounds[Math.min(s.round, ROUNDS - 1)];
  const rows = s.phase === 'over' ? [['Every number', 'Known', 'Known, after each shot']] : [
    ['Most that can be sold', m(LIMIT), m(LIMIT)],
    ['When', 'Last day of the round', 'Last day of the round'],
    ['Is there a call', r.cover ? 'Yes' : 'Not yet', r.cover ? `Yes: ${r.cover.slice(0, 14)}…` : 'Not yet'],
    ['The number', r.cover ? m(r.amount) : 'You decide now', r.cover ? 'Hidden' : 'Nothing to know yet'],
    ['Is it zero', r.cover ? (r.amount ? 'No' : 'Yes') : '–', r.cover ? 'Hidden' : '–'],
  ];
  $('views').replaceChildren(...rows.map(([k, a, b]) => el('tr', {}, el('th', { scope: 'row', textContent: k }), el('td', { textContent: a }), el('td', { textContent: b, className: b === 'Hidden' ? 'hid' : '' }))));
}

async function turn(held) {
  const p = (t) => el('p', { textContent: t });
  if (s.phase === 'over') return [p(`${m(held)} tokens are still in the vault, under the same rule for as long as they stay there.`), el('div', { className: 'acts' }, act('Play again', reset, 'go'))];
  const r = s.rounds[s.round];
  if (s.phase === 'before') {
    const out = el('output', { textContent: '2M' });
    const range = el('input', { type: 'range', min: 0, max: 5, step: 0.25, value: 2, id: 'amount', oninput: () => { out.textContent = Number(range.value) ? `${Number(range.value)}M` : '0'; go.textContent = `Call ${out.textContent}`; } });
    range.setAttribute('aria-label', `Tokens to sell in round ${s.round + 1}, in millions`);
    const go = act('Call 2M', () => callIt(parseEther(String(Number(range.value) * 1e6)))(), 'go');
    return [p(`How much will you sell in round ${s.round + 1}? Once called, the number cannot change. Zero is allowed and looks the same from outside.`), el('div', { className: 'amount' }, out, range),
      el('div', { className: 'acts' }, go, act('Skip the call', async () => { s.rounds[s.round].state = 'none'; say(true, 'No call', `Round ${s.round + 1} starts without one. It can only burn now.`); await begin(false); }))];
  }
  if (s.phase === 'waiting') return [
    p(r.cover ? 'Six days pass before you may shoot. The call is on the chain and out of your hands.' : 'This round has no call. Nothing can be shot in it.'),
    el('div', { className: 'acts' }, act('Go to the shooting window', async () => { w.goTo(w.windowOpen(s.round)); s.phase = 'window'; }, 'go')),
    el('div', { className: 'cheat' }, p('Or try to cheat:'), el('div', { className: 'acts' },
      act('Sell now', async () => { await w.shoot(s.round, r.amount ?? 0n); }), act('Swap the call for another', async () => { await w.call(s.round, LIMIT); }))),
  ];
  const lost = await w.worth(LIMIT < held ? LIMIT : held);
  const got = r.cover ? await w.worth(r.amount) : 0n;
  const kept = await w.worth(LIMIT - (r.amount ?? 0n));
  return [
    ...(r.cover ? [el('div', { className: 'compare' }, el('div', {}, el('b', { textContent: coin(got) }), `if you shoot ${m(r.amount)}. The other ${m(LIMIT - r.amount)} stay yours to call later, worth ${coin(kept)} today.`),
      el('div', {}, el('b', { textContent: `-${coin(lost)}` }), `if you stay silent. ${m(LIMIT)} burn, whatever you called.`))] : [p(`Nothing was called, so nothing can be shot. ${m(LIMIT)} will burn, worth ${coin(lost)} today.`)]),
    el('div', { className: 'acts' }, r.cover ? act(`Shoot ${m(r.amount)}`, shoot, 'go') : null, act('Stay silent', quiet, r.cover ? '' : 'go'), act('Let the market drop first', async () => { const before = await w.worth(LIMIT); await w.marketSells(parseEther('30000000')); say(true, 'Market', `Someone else sold 30M. A full limit fetched ${coin(before)}; now it fetches ${coin(await w.worth(LIMIT))}. The call has not changed.`); })),
    r.cover ? el('div', { className: 'cheat' }, p('Or try to cheat:'), el('div', { className: 'acts' }, act(r.amount === LIMIT ? 'Shoot 1M instead' : `Shoot ${m(LIMIT)} instead`, async () => { await w.shoot(s.round, r.amount === LIMIT ? parseEther('1000000') : LIMIT); }), act('Say it was zero', async () => { if (!r.amount) throw new Error('The call was zero already.'); await w.shoot(s.round, 0n); }))) : null,
  ].filter(Boolean);
}
reset();
