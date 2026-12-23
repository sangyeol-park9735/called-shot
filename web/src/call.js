// What stays with the creator: the number and the salt. Only the cover leaves this file.
import { encodeAbiParameters, keccak256 } from 'viem';

const FIELDS = [{ type: 'uint256' }, { type: 'address' }, { type: 'uint256' }, { type: 'uint256' }, { type: 'bytes32' }];

/** The same hash as CalledShot.coverFor, worked out locally so the number is never sent to a node. */
export const cover = ({ chainId, vault, round, amount, salt }) =>
  keccak256(encodeAbiParameters(FIELDS, [BigInt(chainId), vault, BigInt(round), amount, salt]));

/** The salt comes from a wallet signature, so a creator who loses the note can sign again and get it back.
 *  That works because wallets sign deterministically (RFC 6979). The signature must be kept as secret as the salt. */
export const saltRequest = ({ chainId, vault, round }) => ({
  domain: { name: 'CalledShot', version: '1', chainId, verifyingContract: vault },
  types: { Call: [{ name: 'round', type: 'uint256' }, { name: 'warning', type: 'string' }] },
  primaryType: 'Call',
  message: { round: BigInt(round), warning: 'This signature reveals your call. Sign it only on the page you trust.' },
});
export const saltFrom = (signature) => keccak256(signature);
