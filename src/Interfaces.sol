// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @dev The one PancakeSwap V2 router function this vault uses.
interface IPancakeV2Router {
    function swapExactTokensForTokensSupportingFeeOnTransferTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external;
}

/// @dev ABI shapes the four.meme creation page reads from a template (see "Unverified Royalty" in the
///      OpenFour documentation). Declared here from the documented ABI; no OpenFour source is included.
struct ParamDescriptor {
    string name;
    string abiType;
    uint8 decimals;
    bool optional;
    string title;
    string defaultValue;
    string hint;
    string minValue;
    string maxValue;
}

struct ModuleEncodeSchema {
    string kind;
    uint8 version;
    ParamDescriptor[] params;
}
