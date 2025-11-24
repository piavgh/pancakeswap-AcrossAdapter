/// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

struct BridgeData {
    /// @notice the token to be bridged from source chain. Specify address(0) for native token.
    /// @dev bytes32 for supporting non-evm chain in the future
    bytes32 inputToken;
    /// @notice the token to receive on destination chain
    bytes32 outputToken;
    /// @notice the amount of input token to be bridged
    uint256 inputAmount;
    /// @notice the amount of output token to be received
    /// @dev the amount will change base on the actual amount of input token
    /// actualOutputAmount = outputAmount * actualInputAmount / inputAmount
    /// please take reference on the Dispatcher.sol line 100 and 114
    uint256 outputAmount;
    /// @notice if bridge fails (or not executed), refund to this address on source chain
    address refundRecipient;
    /// @notice target bridge adapter to call
    address target;
    /// @notice custom data for each bridge adapter to decode. relayerFeePct for across
    bytes data;
    /// @notice destination chain id
    uint256 destinationChainId;
    /// @notice recipient address on destination chain
    bytes32 recipient;
    /// @notice message to recipient. eg. for across, will be passed as part of message param in handleV3AcrossMessage
    /// @dev for across, it will be abi.encode(PCSCommand[], address fallbackReceiver)
    bytes recipientMessage;
}

/// @title IBridgeAdapter
/// @notice Interface for calling bridge
interface IBridgeAdapter {
    /// @notice Thrown when caller is not xChainSender
    error NotXChainSender();

    /// @notice Thrown when caller is not contract itself
    error NotSelf();

    /// @notice Emitted whenever bridge happen, the event does not have a lot of data as bridge provider will likely emit one too. eg.
    /// for across, it will emit FundDeposit with all the parameters
    event BridgeStarted(
        bytes32 orderId,
        bytes32 inputToken,
        bytes32 outputToken,
        uint256 inputAmt,
        uint256 outputAmt,
        uint256 destinationChainId
    );

    /// @notice Emitted on the destination chain when executing
    event BridgeSuccess(bytes32 orderId);

    /// @notice Emitted on the destination chain when executing commands fails (eg. swap fail)
    event BridgeFallBackExecuted(bytes32 orderId, address token, uint256 tokenAmount, address receiver);

    /// @notice bridge token from source chain to destination chain
    /// @dev payable for the case of native token bridging
    function bridge(bytes32 orderId, BridgeData memory data) external payable;
}
