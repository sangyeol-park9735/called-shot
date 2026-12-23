// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {IPancakeV2Router, ModuleEncodeSchema, ParamDescriptor} from "./Interfaces.sol";

/// @title CalledShot
/// @notice A creator's token allocation that can leave in one way only: a sale whose size was fixed
///         before the round began, hidden until the moment it happens.
///
///         Public:  the limit per round, the balance, the calendar, whether a round has a call.
///         Private: the size of a called sale, until it is shot.
///
///         A round that is not shot costs the whole limit, burned. That covers a missing call, a lost
///         salt, an oversized call and a creator who simply does not like the price any more. Without
///         this rule a hidden call would be a free option: open it when it pays, stay quiet when it does not.
///
///         There is no withdraw function and no owner override.
///
/// @dev Shaped as a TaxVault template for OpenFour's "Unverified Royalty" (ForwardVault) route, so it is
///      used through EIP-1167 clones. Creator tax that arrives here is paid out only with a shot.
contract CalledShot is Initializable {
    using SafeERC20 for IERC20;

    struct Params {
        address router; // PancakeSwap V2 compatible
        uint256 limitPerRound; // most that can be sold, and what silence burns
        uint64 firstRoundAt; // start of round 0
        uint32 roundLength; // for example 7 days
        uint32 shootingWindow; // last part of each round, for example 1 day
    }

    address public constant BURN = 0x000000000000000000000000000000000000dEaD;
    bytes32 public constant TYPE_ID = keccak256("CalledShot.v1");
    uint256 public constant MAX_CALLS_AT_ONCE = 52;

    address private _token;
    address private _quote;
    address public creator;
    address public router;
    uint256 public limitPerRound;
    uint64 public firstRoundAt;
    uint32 public roundLength;
    uint32 public shootingWindow;
    /// @notice First round that is neither shot nor burned.
    uint64 public nextRound;
    bool private _busy;

    /// @notice keccak256(abi.encode(chainid, vault, round, amount, salt)), zero when nothing is called.
    mapping(uint256 round => bytes32) public callOf;

    event Deposited(address indexed from, uint256 amount);
    event Called(uint256 indexed round, bytes32 cover);
    event Shot(uint256 indexed round, uint256 called, uint256 sold, uint256 received);
    event Silence(uint256 indexed firstRound, uint256 rounds, uint256 burned);
    event TaxPaid(uint256 indexed round, uint256 native, uint256 quote);
    event Retired(uint256 burned);

    error NotCreator();
    error BadParams();
    error TooLateToCall(uint256 round);
    error AlreadyCalled(uint256 round);
    error EmptyCover(uint256 round);
    error TooManyCalls();
    error NotInWindow();
    error AlreadyShot(uint256 round);
    error CallDoesNotMatch();
    error OverLimit();
    error PayoutFailed();
    error Busy();

    modifier onlyCreator() {
        if (msg.sender != creator) revert NotCreator();
        _;
    }

    modifier once() {
        if (_busy) revert Busy();
        _busy = true;
        _;
        _busy = false;
    }

    constructor() {
        _disableInitializers();
    }

    function initialize(address token, address quote, address owner, address[] calldata, bytes calldata initParams)
        external
        initializer
    {
        Params memory p = abi.decode(initParams, (Params));
        if (
            token == address(0) || quote == address(0) || token == quote || owner == address(0) || p.router == address(0)
                || p.limitPerRound == 0 || p.firstRoundAt <= block.timestamp || p.shootingWindow == 0
                || p.shootingWindow > p.roundLength / 2
        ) revert BadParams();
        _token = token;
        _quote = quote;
        creator = owner;
        router = p.router;
        limitPerRound = p.limitPerRound;
        firstRoundAt = p.firstRoundAt;
        roundLength = p.roundLength;
        shootingWindow = p.shootingWindow;
    }

    /// @notice Put tokens under the rule. Rounds missed while the vault was poorer are settled first,
    ///         so a new deposit never pays for them. A plain transfer works too, but skips that step.
    function deposit(uint256 amount) external once {
        _burnMissed(finishedRounds());
        IERC20(_token).safeTransferFrom(msg.sender, address(this), amount);
        emit Deposited(msg.sender, amount);
    }

    // ---------------------------------------------------------------- calling

    /// @notice Fix the size of one or more coming sales. Each round must be called before it begins,
    ///         and a call can never be changed. Calling zero is normal, and looks the same as any other call.
    function call(uint256 firstRound, bytes32[] calldata covers) external onlyCreator {
        if (covers.length > MAX_CALLS_AT_ONCE) revert TooManyCalls();
        for (uint256 i; i < covers.length; ++i) {
            uint256 round = firstRound + i;
            if (block.timestamp >= startOf(round)) revert TooLateToCall(round);
            if (callOf[round] != 0) revert AlreadyCalled(round);
            if (covers[i] == 0) revert EmptyCover(round);
            callOf[round] = covers[i];
            emit Called(round, covers[i]);
        }
    }

    // ---------------------------------------------------------------- shooting

    /// @notice Reveal this round's call and sell it, in one transaction. Works only inside the shooting window.
    function shoot(uint256 called, bytes32 salt, uint256 minReceived) external onlyCreator once returns (uint256 received) {
        (uint256 round, bool open) = clock();
        if (!open) revert NotInWindow();
        if (round < nextRound) revert AlreadyShot(round);
        if (coverFor(round, called, salt) != callOf[round]) revert CallDoesNotMatch();
        if (called > limitPerRound) revert OverLimit();

        _burnMissed(round);
        nextRound = uint64(round + 1);

        // Earlier silence may have burned part of what this call counted on.
        uint256 held = balance();
        uint256 amount = called < held ? called : held;
        if (amount != 0) {
            address[] memory path = new address[](2);
            (path[0], path[1]) = (_token, _quote);
            uint256 before = IERC20(_quote).balanceOf(creator);
            IERC20(_token).forceApprove(router, amount);
            IPancakeV2Router(router).swapExactTokensForTokensSupportingFeeOnTransferTokens(
                amount, minReceived, path, creator, block.timestamp
            );
            IERC20(_token).forceApprove(router, 0);
            received = IERC20(_quote).balanceOf(creator) - before;
        }
        emit Shot(round, called, held - balance(), received);
        _payTax(round);
    }

    /// @notice Burn the limit of every finished round that was not shot. Anyone may call this.
    function burnMissed() external once {
        _burnMissed(finishedRounds());
    }

    /// @notice Burn everything that is left and end the calendar's hold on it.
    function retire() external onlyCreator once {
        uint256 all = balance();
        IERC20(_token).safeTransfer(BURN, all);
        emit Retired(all);
    }

    function _burnMissed(uint256 upTo) private {
        uint256 first = nextRound;
        if (upTo <= first) return;
        uint256 missed = upTo - first;
        nextRound = uint64(upTo);
        uint256 held = balance();
        // Written as a division so that a very long silence cannot overflow.
        uint256 burned = missed > held / limitPerRound ? held : missed * limitPerRound;
        if (burned != 0) IERC20(_token).safeTransfer(BURN, burned);
        emit Silence(first, missed, burned);
    }

    function _payTax(uint256 round) private {
        uint256 native = address(this).balance;
        uint256 quote = IERC20(_quote).balanceOf(address(this));
        if (quote != 0) IERC20(_quote).safeTransfer(creator, quote);
        if (native != 0) {
            (bool ok,) = payable(creator).call{value: native}("");
            if (!ok) revert PayoutFailed();
        }
        if (native != 0 || quote != 0) emit TaxPaid(round, native, quote);
    }

    // ---------------------------------------------------------------- reading

    function coverFor(uint256 round, uint256 amount, bytes32 salt) public view returns (bytes32) {
        return keccak256(abi.encode(block.chainid, address(this), round, amount, salt));
    }

    function startOf(uint256 round) public view returns (uint256) {
        return firstRoundAt + round * roundLength;
    }

    /// @return round the round in progress (0 before the calendar starts)
    /// @return open  whether its shooting window is open
    function clock() public view returns (uint256 round, bool open) {
        if (block.timestamp < firstRoundAt) return (0, false);
        uint256 elapsed = block.timestamp - firstRoundAt;
        round = elapsed / roundLength;
        open = elapsed % roundLength >= roundLength - shootingWindow;
    }

    function finishedRounds() public view returns (uint256 n) {
        (n,) = clock();
    }

    function balance() public view returns (uint256) {
        return IERC20(_token).balanceOf(address(this));
    }

    /// @notice Tokens already lost to silence but not yet burned by a transaction.
    function owedToFire() external view returns (uint256) {
        uint256 done = finishedRounds();
        if (done <= nextRound) return 0;
        uint256 missed = done - nextRound;
        uint256 held = balance();
        return missed > held / limitPerRound ? held : missed * limitPerRound;
    }

    // ---------------------------------------------------------------- OpenFour TaxVault template surface

    receive() external payable {}

    /// @dev Nothing to record: the payout reads the balance.
    function onERC20TaxReceived(address, uint256) external {}

    function updateShares(address, address, uint256, uint256) external {}

    function taxVaultToken() external view returns (address) {
        return _token;
    }

    function taxVaultQuote() external view returns (address) {
        return _quote;
    }

    function taxVaultTypeId() external pure returns (bytes32) {
        return TYPE_ID;
    }

    /// @notice The template author's 6% is waived, so all of the creator tax reaches this vault.
    function authorWallet() external pure returns (address) {
        return address(0);
    }

    /// @notice Tells the token creation page which fields to show. Order and types match `Params`.
    function moduleEncodeSchema() external pure returns (ModuleEncodeSchema memory) {
        ParamDescriptor[] memory p = new ParamDescriptor[](5);
        p[0] = ParamDescriptor("router", "address", 0, false, "Swap router", "0x10ED43C718714eb63d5aA57B78B54704E256024E", "PancakeSwap V2 router on BSC", "", "");
        p[1] = ParamDescriptor("limitPerRound", "uint256", 18, false, "Limit per round", "", "Most you can sell in one round, and what a silent round burns", "", "");
        p[2] = ParamDescriptor("firstRoundAt", "uint64", 0, false, "First round starts", "", "Unix time. Leave time to finish the bonding curve first", "", "");
        p[3] = ParamDescriptor("roundLength", "uint32", 0, false, "Round length", "604800", "Seconds. 604800 is one week", "", "");
        p[4] = ParamDescriptor("shootingWindow", "uint32", 0, false, "Shooting window", "86400", "Seconds at the end of each round when a sale may happen", "", "");
        return ModuleEncodeSchema("taxvault", 1, p);
    }
}
