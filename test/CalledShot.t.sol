// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Base} from "./Base.t.sol";
import {CalledShot} from "../src/CalledShot.sol";
import {ModuleEncodeSchema} from "../src/Interfaces.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";

contract CalledShotTest is Base {
    function test_called_sale_goes_through_in_its_window() public {
        _call(0, 3_000_000 ether);
        _toWindow(0);
        uint256 want = pool.quote(3_000_000 ether, address(token), address(bnb));
        assertEq(_shoot(3_000_000 ether), want);
        assertEq(bnb.balanceOf(creator), want);
        assertEq(token.balanceOf(creator), 0, "the creator never holds the tokens");
        assertEq(vault.balance(), ALLOCATION - 3_000_000 ether);
    }

    function test_calling_zero_keeps_everything() public {
        _call(0, 0);
        _toWindow(0);
        assertEq(_shoot(0), 0);
        vm.warp(vault.startOf(1));
        vault.burnMissed();
        assertEq(vault.balance(), ALLOCATION);
    }

    function test_silence_burns_the_limit_and_anyone_can_enforce_it() public {
        _call(0, 1 ether); // called, never shot
        vm.warp(vault.startOf(1));
        assertEq(vault.owedToFire(), LIMIT);
        vm.prank(stranger);
        vault.burnMissed();
        assertEq(token.balanceOf(vault.BURN()), LIMIT);
        vault.burnMissed(); // second time changes nothing
        assertEq(token.balanceOf(vault.BURN()), LIMIT);
    }

    function test_missing_call_costs_the_same_as_an_unshot_call() public {
        vm.warp(vault.startOf(3));
        vault.burnMissed();
        assertEq(token.balanceOf(vault.BURN()), 3 * LIMIT);
    }

    function test_shot_first_settles_the_silence_before_it() public {
        _call(2, 1_000_000 ether);
        _toWindow(2);
        _shoot(1_000_000 ether);
        assertEq(token.balanceOf(vault.BURN()), 2 * LIMIT);
        assertEq(vault.nextRound(), 3);
    }

    function test_amount_cannot_change_after_the_call() public {
        _call(0, 1_000_000 ether);
        _toWindow(0);
        vm.startPrank(creator);
        vm.expectRevert(CalledShot.CallDoesNotMatch.selector);
        vault.shoot(5_000_000 ether, SALT, 0);
        vm.expectRevert(CalledShot.CallDoesNotMatch.selector);
        vault.shoot(0, SALT, 0);
    }

    function test_call_cannot_be_replaced_or_made_late() public {
        _call(0, 1 ether);
        bytes32[] memory c = new bytes32[](1);
        c[0] = vault.coverFor(0, 2 ether, SALT);
        vm.startPrank(creator);
        vm.expectRevert(abi.encodeWithSelector(CalledShot.AlreadyCalled.selector, 0));
        vault.call(0, c);
        vm.warp(vault.startOf(1));
        vm.expectRevert(abi.encodeWithSelector(CalledShot.TooLateToCall.selector, 1));
        vault.call(1, c);
    }

    function test_no_shot_outside_the_window() public {
        _call(0, 1 ether);
        vm.startPrank(creator);
        vm.expectRevert(CalledShot.NotInWindow.selector);
        vault.shoot(1 ether, SALT, 0);
        vm.warp(vault.startOf(0) + 6 days - 1);
        vm.expectRevert(CalledShot.NotInWindow.selector);
        vault.shoot(1 ether, SALT, 0);
        vm.warp(vault.startOf(1));
        vm.expectRevert(CalledShot.NotInWindow.selector);
        vault.shoot(1 ether, SALT, 0);
    }

    function test_window_edges_are_exact() public {
        _call(0, 0);
        _call(1, 0);
        vm.warp(vault.startOf(0) + 6 days);
        _shoot(0);
        vm.warp(vault.startOf(2) - 1);
        _shoot(0);
        assertEq(vault.nextRound(), 2);
    }

    function test_one_shot_per_round() public {
        _call(0, 1 ether);
        _toWindow(0);
        _shoot(1 ether);
        vm.expectRevert(abi.encodeWithSelector(CalledShot.AlreadyShot.selector, 0));
        _shoot(1 ether);
    }

    function test_a_call_over_the_limit_cannot_be_shot_so_it_burns() public {
        _call(0, LIMIT + 1);
        _toWindow(0);
        vm.expectRevert(CalledShot.OverLimit.selector);
        _shoot(LIMIT + 1);
        vm.warp(vault.startOf(1));
        vault.burnMissed();
        assertEq(token.balanceOf(vault.BURN()), LIMIT);
    }

    function test_uncalled_round_cannot_be_shot() public {
        _toWindow(0);
        vm.expectRevert(CalledShot.CallDoesNotMatch.selector);
        _shoot(0);
    }

    function test_only_the_creator_calls_shoots_and_retires() public {
        _call(0, 1 ether);
        _toWindow(0);
        vm.startPrank(stranger);
        vm.expectRevert(CalledShot.NotCreator.selector);
        vault.shoot(1 ether, SALT, 0);
        vm.expectRevert(CalledShot.NotCreator.selector);
        vault.call(5, new bytes32[](1));
        vm.expectRevert(CalledShot.NotCreator.selector);
        vault.retire();
    }

    function test_price_guard_reverts_and_the_call_survives() public {
        _call(0, 1_000_000 ether);
        _toWindow(0);
        vm.prank(creator);
        vm.expectRevert("price moved");
        vault.shoot(1_000_000 ether, SALT, 100 ether);
        assertGt(_shoot(1_000_000 ether), 0);
    }

    function test_tax_waits_for_a_shot_and_survives_a_silence() public {
        vm.deal(address(this), 3 ether);
        (bool ok,) = address(vault).call{value: 3 ether}("");
        assertTrue(ok);
        bnb.transfer(address(vault), 2 ether);
        vm.warp(vault.startOf(1));
        vault.burnMissed();
        assertEq(creator.balance, 0, "a silent round pays no tax");
        _call(2, 0);
        _toWindow(2);
        _shoot(0);
        assertEq(creator.balance, 3 ether);
        assertEq(bnb.balanceOf(creator), 2 ether);
    }

    function test_a_late_deposit_does_not_pay_for_old_silence() public {
        CalledShot empty = _clone(_params());
        vm.warp(empty.startOf(4));
        token.approve(address(empty), 10 ether);
        empty.deposit(10 ether);
        empty.burnMissed();
        assertEq(empty.balance(), 10 ether);
    }

    function test_retire_burns_the_rest() public {
        vm.prank(creator);
        vault.retire();
        assertEq(vault.balance(), 0);
        assertEq(token.balanceOf(vault.BURN()), ALLOCATION);
    }

    function test_many_rounds_can_be_called_at_once() public {
        bytes32[] memory c = new bytes32[](8);
        for (uint256 i; i < 8; ++i) c[i] = vault.coverFor(i, i * 1 ether, SALT);
        vm.prank(creator);
        vault.call(0, c);
        for (uint256 i; i < 8; ++i) {
            _toWindow(i);
            _shoot(i * 1 ether);
        }
        assertEq(vault.balance(), ALLOCATION - 28 ether);
        vm.prank(creator);
        vm.expectRevert(CalledShot.TooManyCalls.selector);
        vault.call(20, new bytes32[](53));
    }

    function test_template_and_clone_can_be_set_up_once_only() public {
        vm.expectRevert();
        implementation.initialize(address(token), address(bnb), creator, new address[](0), abi.encode(_params()));
        vm.expectRevert();
        vault.initialize(address(token), address(bnb), creator, new address[](0), abi.encode(_params()));
    }

    function test_bad_settings_are_refused() public {
        CalledShot.Params[5] memory bad = [_params(), _params(), _params(), _params(), _params()];
        bad[0].router = address(0);
        bad[1].limitPerRound = 0;
        bad[2].firstRoundAt = uint64(block.timestamp);
        bad[3].shootingWindow = 0;
        bad[4].shootingWindow = bad[4].roundLength / 2 + 1;
        for (uint256 i; i < 5; ++i) {
            CalledShot v = CalledShot(payable(Clones.clone(address(implementation))));
            vm.expectRevert(CalledShot.BadParams.selector);
            v.initialize(address(token), address(bnb), creator, new address[](0), abi.encode(bad[i]));
        }
    }

    function test_schema_matches_the_params_it_describes() public view {
        ModuleEncodeSchema memory s = vault.moduleEncodeSchema();
        string[5] memory names = ["router", "limitPerRound", "firstRoundAt", "roundLength", "shootingWindow"];
        string[5] memory types = ["address", "uint256", "uint64", "uint32", "uint32"];
        assertEq(s.params.length, 5);
        for (uint256 i; i < 5; ++i) {
            assertEq(s.params[i].name, names[i]);
            assertEq(s.params[i].abiType, types[i]);
        }
    }

    // ------------------------------------------------------------- fuzz

    function testFuzz_only_the_exact_call_opens(uint256 called, uint256 tried, bytes32 salt, bytes32 trySalt) public {
        called = bound(called, 0, LIMIT);
        bytes32[] memory c = new bytes32[](1);
        c[0] = vault.coverFor(0, called, salt);
        vm.prank(creator);
        vault.call(0, c);
        _toWindow(0);
        vm.prank(creator);
        if (tried != called || trySalt != salt) vm.expectRevert(CalledShot.CallDoesNotMatch.selector);
        vault.shoot(tried, trySalt, 0);
    }

    function testFuzz_a_call_does_not_open_another_round_or_vault(uint256 amount) public {
        amount = bound(amount, 0, LIMIT);
        CalledShot other = _clone(_params());
        assertTrue(vault.coverFor(0, amount, SALT) != vault.coverFor(1, amount, SALT));
        assertTrue(vault.coverFor(0, amount, SALT) != other.coverFor(0, amount, SALT));
    }

    function testFuzz_silence_never_overflows_and_never_burns_more_than_held(uint256 jump, uint256 held) public {
        CalledShot v = _clone(_params());
        held = bound(held, 0, 700_000_000 ether);
        token.transfer(address(v), held);
        vm.warp(start + bound(jump, 0, 500_000 days));
        uint256 rounds = v.finishedRounds();
        uint256 owed = v.owedToFire();
        v.burnMissed();
        uint256 want = rounds * LIMIT < held ? rounds * LIMIT : held;
        assertEq(owed, want);
        assertEq(held - v.balance(), want);
    }
}
