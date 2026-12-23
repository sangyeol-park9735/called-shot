// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {CalledShot} from "../src/CalledShot.sol";
import {DemoToken} from "../src/demo/DemoMarket.sol";

interface IRouter {
    function addLiquidityETH(address token, uint256 a, uint256 b, uint256 c, address to, uint256 deadline) external payable;
}

interface IForwardVault {
    function initialize(address token, address quote, address owner, address[] calldata roles, bytes calldata initParams) external;
    function clonedVault() external view returns (address);
}

struct OuterParams {
    address template;
    bytes initData;
}

/// @notice Runs against a local copy of BNB Smart Chain: the real PancakeSwap V2 router and the real,
///         deployed OpenFour ForwardVault code. Nothing is sent to the chain.
///         BSC_RPC=https://... forge test --match-contract Fork
contract ForkTest is Test {
    address constant ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    address constant FORWARD_VAULT = 0xD3917AA849ec5122a4C0D48e054fa3B5514C47e4;
    address creator = makeAddr("creator");

    function test_real_forward_vault_clones_funds_and_pays_through_the_template() public {
        string memory rpc = vm.envOr("BSC_RPC", string(""));
        if (bytes(rpc).length == 0) return vm.skip(true);
        vm.createSelectFork(rpc);

        DemoToken token = new DemoToken("Eight Ball Cat", "8CAT", 1_000_000_000 ether);
        vm.deal(address(this), 200 ether);
        token.approve(ROUTER, type(uint256).max);
        IRouter(ROUTER).addLiquidityETH{value: 100 ether}(address(token), 200_000_000 ether, 0, 0, address(this), block.timestamp);

        CalledShot template = new CalledShot();
        bytes memory inner = abi.encode(CalledShot.Params(ROUTER, 5_000_000 ether, uint64(block.timestamp + 1 days), 7 days, 1 days));
        IForwardVault outer = IForwardVault(Clones.clone(FORWARD_VAULT));
        outer.initialize(address(token), WBNB, creator, new address[](0), abi.encode(OuterParams(address(template), inner)));

        CalledShot vault = CalledShot(payable(outer.clonedVault()));
        assertEq(vault.creator(), creator);
        assertEq(vault.taxVaultToken(), address(token));

        // Creator tax arrives at the real ForwardVault as BNB. The author's share is waived, so all of it comes through.
        (bool ok,) = address(outer).call{value: 1 ether}("");
        assertTrue(ok);
        assertEq(address(vault).balance, 1 ether);

        token.transfer(address(vault), 40_000_000 ether);
        bytes32[] memory c = new bytes32[](1);
        c[0] = vault.coverFor(0, 3_000_000 ether, "salt");
        vm.prank(creator);
        vault.call(0, c);
        vm.warp(vault.startOf(0) + 6 days + 1);
        vm.prank(creator);
        uint256 received = vault.shoot(3_000_000 ether, "salt", 1 ether);
        assertGt(received, 1 ether);
        assertEq(IERC20(WBNB).balanceOf(creator), received);
        assertEq(creator.balance, 1 ether);
        emit log_named_decimal_uint("sold on the real PancakeSwap router, WBNB received", received, 18);
    }

    receive() external payable {}
}
