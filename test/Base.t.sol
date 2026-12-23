// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {CalledShot} from "../src/CalledShot.sol";
import {DemoToken, DemoPool} from "../src/demo/DemoMarket.sol";

abstract contract Base is Test {
    uint256 constant LIMIT = 5_000_000 ether;
    uint256 constant ALLOCATION = 40_000_000 ether;
    bytes32 constant SALT = keccak256("salt");
    address creator = makeAddr("creator");
    address stranger = makeAddr("stranger");
    uint64 start;
    CalledShot implementation;
    CalledShot vault;
    DemoToken token;
    DemoToken bnb;
    DemoPool pool;

    function setUp() public virtual {
        vm.warp(1_800_000_000);
        start = uint64(block.timestamp + 3 days);
        token = new DemoToken("Eight Ball Cat", "8CAT", 1_000_000_000 ether);
        bnb = new DemoToken("Play BNB", "pBNB", 1_000 ether);
        pool = new DemoPool();
        token.transfer(address(pool), 200_000_000 ether);
        bnb.transfer(address(pool), 100 ether);
        implementation = new CalledShot();
        vault = _clone(_params());
        token.transfer(address(vault), ALLOCATION);
    }

    function _params() internal view returns (CalledShot.Params memory) {
        return CalledShot.Params(address(pool), LIMIT, start, 7 days, 1 days);
    }

    function _clone(CalledShot.Params memory p) internal returns (CalledShot v) {
        v = CalledShot(payable(Clones.clone(address(implementation))));
        v.initialize(address(token), address(bnb), creator, new address[](0), abi.encode(p));
    }

    function _call(uint256 round, uint256 amount) internal {
        bytes32[] memory c = new bytes32[](1);
        c[0] = vault.coverFor(round, amount, SALT);
        vm.prank(creator);
        vault.call(round, c);
    }

    function _toWindow(uint256 round) internal {
        vm.warp(vault.startOf(round) + 6 days + 1);
    }

    function _shoot(uint256 amount) internal returns (uint256) {
        vm.prank(creator);
        return vault.shoot(amount, SALT, 0);
    }
}
