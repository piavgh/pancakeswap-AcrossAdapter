// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

struct SwapData {
    /// @notice inputToken for swap
    address inputToken;
    /// @notice input amount required for swap
    uint256 inputAmount;
    /// @notice If true, will transfer erc20 token to target before swap instead of inputToken.approve(target, inputAmount)
    /// @dev if target is universal router and inputToken is erc20 token, set as true
    bool shouldTransferTokensBeforeSwap;
    /// @notice target address for swap. eg. smart router / universal router
    address target;
    /// @notice input data when calling target
    bytes input;
}
