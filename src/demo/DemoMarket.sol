// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {CalledShot} from "../CalledShot.sol";

// SIMULATION ONLY. A play token and a play pool for the browser demo and the tests.

contract DemoToken is ERC20 {
    constructor(string memory n, string memory s, uint256 supply) ERC20(n, s) {
        _mint(msg.sender, supply);
    }
}

/// @dev Constant product pool with PancakeSwap V2's 0.25% fee and its router call shape.
contract DemoPool {
    function swapExactTokensForTokensSupportingFeeOnTransferTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external {
        require(block.timestamp <= deadline, "expired");
        uint256 out = quote(amountIn, path[0], path[1]);
        require(out >= amountOutMin, "price moved");
        ERC20(path[0]).transferFrom(msg.sender, address(this), amountIn);
        ERC20(path[1]).transfer(to, out);
    }

    function quote(uint256 amountIn, address from, address to) public view returns (uint256) {
        uint256 x = ERC20(from).balanceOf(address(this));
        uint256 y = ERC20(to).balanceOf(address(this));
        uint256 paid = amountIn * 9975;
        return paid * y / (x * 10000 + paid);
    }
}

/// @dev Builds one demo world: token, play BNB, pool, and a vault cloned the way OpenFour clones templates.
contract DemoWorld {
    DemoToken public token;
    DemoToken public bnb;
    DemoPool public pool;
    CalledShot public vault;

    constructor(address creator, uint64 firstRoundAt, uint256 limit, uint256 allocation) {
        token = new DemoToken("Eight Ball Cat", "8CAT", 1_000_000_000 ether);
        bnb = new DemoToken("Play BNB", "pBNB", 1_000 ether);
        pool = new DemoPool();
        token.transfer(address(pool), 200_000_000 ether);
        bnb.transfer(address(pool), 100 ether);
        vault = CalledShot(payable(Clones.clone(address(new CalledShot()))));
        vault.initialize(address(token), address(bnb), creator, new address[](0),
            abi.encode(CalledShot.Params(address(pool), limit, firstRoundAt, 7 days, 1 days)));
        token.transfer(address(vault), allocation);
        token.transfer(msg.sender, token.balanceOf(address(this)));
        bnb.transfer(msg.sender, bnb.balanceOf(address(this)));
    }
}
