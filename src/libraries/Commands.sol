// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

library Commands {
    /// @notice for swapping tokens
    uint256 constant SWAP = 0x00;

    /// @notice for bridging token to another chain
    uint256 constant BRIDGE = 0x01;

    /// @notice for sweeping token from contract
    uint256 constant SWEEP = 0x02;

    /// @notice for transferring token (or native eth) from contract
    uint256 constant TRANSFER = 0x03;

    /// @notice for wrapping WETH->ETH
    uint256 constant WRAP_ETH = 0x04;

    /// @notice for ybwrapping ETH->WETH
    uint256 constant UNWRAP_WETH = 0x05;
}
