// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Base} from "./Base.t.sol";
import {CalledShot} from "../src/CalledShot.sol";
import {DemoToken} from "../src/demo/DemoMarket.sol";
import {Test} from "forge-std/Test.sol";

/// @dev A creator who calls, forgets, cheats, shoots, waits and gets burned in any order.
contract Player is Test {
    CalledShot vault;
    DemoToken token;
    address creator;
    mapping(uint256 => uint256) called;
    mapping(uint256 => bool) public shot;
    uint256 public sold;
    uint256 public shots;
    uint256 public burns;

    constructor(CalledShot v, DemoToken t, address c) {
        (vault, token, creator) = (v, t, c);
    }

    function callAhead(uint256 ahead, uint256 amount) external {
        (uint256 round,) = vault.clock();
        round += 1 + ahead % 3;
        amount = bound(amount, 0, vault.limitPerRound() * 11 / 10);
        if (vault.callOf(round) != 0) return;
        bytes32[] memory c = new bytes32[](1);
        c[0] = vault.coverFor(round, amount, bytes32(round));
        vm.prank(creator);
        vault.call(round, c);
        called[round] = amount;
    }

    function shoot(bool honest, uint256 lie) external {
        (uint256 round,) = vault.clock();
        if (block.timestamp < vault.startOf(0)) return;
        vm.warp(vault.startOf(round) + 6 days + 1 hours);
        uint256 amount = honest ? called[round] : lie;
        uint256 before = vault.balance();
        uint256 fire = token.balanceOf(vault.BURN());
        vm.prank(creator);
        try vault.shoot(amount, bytes32(round), 0) {
            require(!shot[round] && amount == called[round], "a wrong call was shot");
            shot[round] = true;
            shots++;
            uint256 out = before - vault.balance() - (token.balanceOf(vault.BURN()) - fire);
            require(out <= vault.limitPerRound(), "over the limit");
            sold += out;
        } catch {}
    }

    function wait_(uint256 t) external {
        vm.warp(block.timestamp + bound(t, 1 hours, 9 days));
    }

    function burn() external {
        vault.burnMissed();
        burns++;
    }
}

contract InvariantTest is Base {
    Player player;

    function setUp() public override {
        super.setUp();
        player = new Player(vault, token, creator);
        targetContract(address(player));
    }

    function invariant_tokens_leave_only_by_sale_or_fire() public view {
        assertEq(ALLOCATION, vault.balance() + player.sold() + token.balanceOf(vault.BURN()));
        assertEq(token.balanceOf(creator), 0);
    }

    function invariant_never_more_than_one_limit_per_round() public view {
        (uint256 round,) = vault.clock();
        assertLe(ALLOCATION - vault.balance(), (round + 1) * LIMIT);
    }

    function invariant_every_settled_round_was_shot_or_burned() public view {
        uint256 silent;
        for (uint256 r; r < vault.nextRound(); ++r) if (!player.shot(r)) silent++;
        uint256 fire = token.balanceOf(vault.BURN());
        if (vault.balance() != 0) assertEq(fire, silent * LIMIT);
        else assertLe(fire, silent * LIMIT);
    }
}
