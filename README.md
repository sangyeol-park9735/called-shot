# Called Shot

**A token creator must fix each week's sale before the week begins. The size stays hidden until the sale. If the creator goes quiet, the full weekly limit burns.**

Called Shot is a vault for creator allocations, written as a TaxVault template for [OpenFour](https://github.com/four-meme-community/openfour-docs), Four.meme's open launch framework.

> The web demo is a **simulation**. It runs the real vault bytecode in an Ethereum virtual machine inside the page, with play tokens and a play pool. No wallet, no network, no real token. Nothing is deployed to mainnet and the contract is not audited.

![Scoreboard after three rounds: 2M sold, 5M burned, 0 sold by choice](docs/rounds.png)

## Problem and users

Creators sell. Today they have two bad ways to do it.

| | Holders get | Creator gets |
| --- | --- | --- |
| Sell quietly | A surprise on the chart | A reputation for dumping |
| Announce the amount | Warning, and so do bots | Front-run by everyone who read it |
| **Called Shot** | A hard limit, a calendar, and a burn if the creator dodges | A size nobody can trade against early |

Users: creators who need income without a dump, and holders who want a limit that does not depend on a promise. For Four.meme, it gives the creator tax a condition: the tax is paid out only with a shot, so income and discipline arrive in the same transaction.

## Rules

1. **Call.** Before a round starts, the creator stores one hash per round. Zero is a valid call.
2. **Shoot.** In the last day of the round, the creator reveals the number and the vault sells exactly that amount in the same transaction.
3. **Silence burns.** No call, no shot, wrong number, lost salt: the full limit for the round burns. Anyone can send that transaction.
4. **One way out.** No withdraw function, no owner override, no pause.

Rule 3 is the point. A hidden commitment without a penalty is a free option: reveal it when the price is good, forget it when the price is bad. Burning only the called amount would not work either, because the vault cannot know what a silent creator called. So silence costs the maximum. It is never cheaper than shooting.

## Who knows what

| Fact | Creator | Holders, bots, Four.meme |
| --- | --- | --- |
| Limit per round, balance, calendar | yes | yes |
| Whether a round has a call | yes | yes |
| Size of the call | yes | after the shot |
| Whether the call is zero | yes | after the shot |
| Size of a call that burned | yes | never |

How the rules are checked: the cover is `keccak256(chainId, vault, round, amount, salt)`. The contract recomputes it at the shot, so the number cannot change and cannot be reused in another round, vault or chain. The salt is 32 bytes, derived in the wallet from an EIP-712 signature. Guessing amounts does not open a cover, and the creator can derive the salt again instead of storing it.

## Architecture

```
creator --call(round, covers)--> CalledShot <--tokens, creator tax-- OpenFour launch
creator --shoot(amount, salt, min)--> CalledShot --amount--> PancakeSwap V2 --BNB--> creator
anyone  --burnMissed()--> CalledShot --missed limits--> 0x...dEaD
```

| Path | Job |
| --- | --- |
| `src/CalledShot.sol` | The vault. 9,166 bytes, used through EIP-1167 clones |
| `src/Interfaces.sol` | Our own declarations of the documented OpenFour and PancakeSwap calls |
| `src/demo/DemoMarket.sol` | Play token, play pool. Simulation only |
| `web/` | The demo page. `src/call.js` builds covers, `src/world.js` runs the EVM |

OpenFour route: "Unverified Royalty" through ForwardVault. The template returns its own field descriptions through `moduleEncodeSchema()`, so a launch page can draw the form. `authorWallet()` returns zero, which waives the template author's share.

## Tests

```sh
forge install foundry-rs/forge-std OpenZeppelin/openzeppelin-contracts@v5.4.0 --no-git
forge test --no-match-contract Fork
BSC_RPC=https://bsc-rpc.publicnode.com forge test --match-contract Fork
cd web && npm install && npm run dev
npm test && npm run build && npm run test:browser
```

| Check | Result |
| --- | --- |
| Unit and fuzz | 24 pass, fuzz tests at 512 runs |
| Invariants | 3 pass: tokens leave only by sale or fire; never more than one limit per round; every settled round was shot or burned |
| BSC mainnet fork | 1 pass: clones the template through the live ForwardVault code, sells 3M play tokens on the live PancakeSwap router in a pool the test creates, passes 1 BNB of tax through |
| Rules removed one at a time | 8 of 8 removals make a test fail |
| Browser | 1 full game: four cheats refused, silence burned, zero kept, no request leaves the page |

The fork test runs on a local copy of the chain. It spends nothing and deploys nothing.

## Threat model

| Attack | Answer | Left over |
| --- | --- | --- |
| Creator changes the number | Hash mismatch, refused | none |
| Creator waits to see the price | Silence burns the limit | A creator may still accept the burn |
| Creator calls zero forever | Allowed. Nothing is sold | Holders see zero only after each shot |
| Bot guesses the amount from the hash | 32-byte salt | none known |
| Bot watches the mempool at the shot | `minReceived` price guard; refused shots keep the call | Use a private relay. The guard limits loss, it does not hide the transaction |
| Creator tells a friend | Not preventable | The limit and calendar still cap the damage |
| Creator sells from another wallet | Outside the vault | See misuse |
| Old silence charged to a new deposit | `deposit()` settles old rounds first | A plain transfer skips that step |
| Router fails or liquidity is gone | Sale reverts, call survives until the window closes | Then the limit burns |

## Known limitations

- Only tokens inside the vault are bound.
- The limit is public, so traders can still price in the worst case.
- After several shots, a pattern may be visible.
- The shooting window is one day. A creator who loses access to the wallet loses one limit per round.
- Tax that arrives stays in the vault until the next shot. It is never paid if there is no next shot.
- The salt comes back only from a wallet that signs the same message the same way every time. Ordinary key wallets do; some smart wallets do not, and need the salt saved.
- Anyone who tricks the creator into signing that message learns the salt.
- One router and one pair direction. No audit.

## Misuse risks

- **False comfort.** A creator can lock a little and hold a lot elsewhere. An interface should show the vault balance as a share of supply, next to the other large holders.
- **Burn as marketing.** Going silent on purpose burns supply and may be sold as good news. The event is called `Silence`, not `Burn`, so a page can report it as a missed shot.
- **Insider trading.** Hidden numbers are valuable. The vault cannot stop a leak.

## Prior work, and what is new

Commit and reveal is decades old. Vesting contracts, token lockers and scheduled sells are common, and burning unclaimed tokens is not new. Their schedules are either fully public or fully up to the seller.

New here is the combination: a hidden size inside a public limit, a mandatory call where zero looks like any other number, reveal and sale in one transaction, and silence priced at the maximum. We did not find an OpenFour template that does this; that was a search of public documents, not a complete survey.

The contract, demo and tests in this repository were written for this hackathon. The OpenFour documentation carries no license, so none of its code is copied here.

## Next milestone

Deploy the template to BSC testnet, register it with an OpenFour launch there, run four one-hour rounds with an outside creator, and publish every transaction. Then an audit, before any real allocation.

## License

MIT. Uses OpenZeppelin Contracts and viem (MIT), ethereumjs (MIT and MPL-2.0 packages) and Sofia Sans.
