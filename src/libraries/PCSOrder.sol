// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IAllowanceTransfer} from "permit2/src/interfaces/IAllowanceTransfer.sol";

struct PCSCommand {
    /// @notice command type
    uint256 command;
    /// @notice command data, abi encoded data for the command
    bytes commandData;
}

struct PCSOrderData {
    /// @notice input token address. set as Constant.ETH for native token
    bytes32 inputToken;
    /// @notice input amount
    uint256 inputAmount;
    /// @notice list of PCS commands to execute
    PCSCommand[] commands;
    /// @notice permit2 data abi.encode(Permit2Data)
    /// @dev if permit2Data length=0, input token will be transfer via token.safeTransferFrom
    /// @dev if permit2Data is set, input token will be transfer via permit2.transferFrom
    bytes permit2Data;
}

struct Permit2Data {
    /// @notice permit2 permitSingle
    IAllowanceTransfer.PermitSingle permitSingle;
    /// @notice permit2 signature
    bytes signature;
}
