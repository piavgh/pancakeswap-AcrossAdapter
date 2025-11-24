/// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface IDispatcher {
    /// @notice thrown when command not supported
    error CommandNotSupported(uint256 command);

    /// @notice thrown when swap target function is not whitelisted
    error SwapFunctionNotWhitelisted();

    /// @notice thrown when there's insuffcient input token to bridge
    error InsufficientBridgeInputBalance();

    /// @notice thrown when swap command fails
    error FailSwapCall(bytes32 orderId, address target);

    /// @notice thrown when bridge adapter is not whitelisted
    error BridgeAdapterNotWhitelisted();

    /// @notice thrown when address(0) was used when it should not be
    error AddressZero();

    /// @notice thrown when invalid selector was used in setTargetFunctionWhitelist
    error InvalidWhitelistSelector();

    /// @notice emitted whenever swap's function selector whitelisted status is updated
    event SetSwapFunctionWhitelist(address indexed target, bytes4 selector, bool whitelisted);

    /// @notice emitted whenever bridge adapter whitelist status is updated
    event SetBridgeAdapterWhitelist(address indexed adapter, bool whitelisted);
}
