// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";
import {ReentrancyGuardTransient} from "../base/ReentrancyGuardTransient.sol";
import {IAcrossV3SpokePool} from "../interfaces/external/IAcrossV3SpokePool.sol";
import {IBridgeAdapter, BridgeData} from "../interfaces/IBridgeAdapter.sol";
import {LibAddress} from "../libraries/LibAddress.sol";
import {PCSCommand} from "../libraries/PCSOrder.sol";
import {Commands} from "../libraries/Commands.sol";
import {Dispatcher} from "../Dispatcher.sol";
import {Payments} from "../libraries/Payments.sol";

/// @title AcrossAdapter
/// @notice Adapter for bridging asset via Across
contract AcrossAdapter is IBridgeAdapter, Dispatcher, ReentrancyGuardTransient, Pausable {
    using LibAddress for bytes32;
    using LibAddress for address;
    using SafeTransferLib for ERC20;
    using SafeTransferLib for address;

    error NotV3SpokePool();
    error BridgeCommandNotAllowed();
    error InvalidOutputAmount();

    struct AcrossData {
        address exclusiveRelayer;
        uint32 exclusivityDeadline;
        uint32 quoteTimestamp; // time when we retrieved the quote
        uint32 fillDeadline;
    }

    IAcrossV3SpokePool public immutable v3spokePool;
    address public immutable xChainSender;

    constructor(address _v3spokePool, address _weth, address _xChainSender, address owner) Dispatcher(owner, _weth) {
        v3spokePool = IAcrossV3SpokePool(_v3spokePool);
        xChainSender = _xChainSender;
    }

    /// @inheritdoc IBridgeAdapter
    function bridge(bytes32 orderId, BridgeData memory bridgeData)
        external
        payable
        override
        nonReentrant
        whenNotPaused
    {
        if (msg.sender != xChainSender) revert NotXChainSender();

        AcrossData memory acrossData = abi.decode(bridgeData.data, (AcrossData));

        if (bridgeData.outputAmount == 0) revert InvalidOutputAmount();

        address recipient = bridgeData.recipient.toAddress();
        if (bridgeData.refundRecipient == address(0) || recipient == address(0)) {
            revert AddressZero();
        }
        // do not need to check fillDeadline and exclusivityDeadline due to reorg issue on Across API
        // Across will handle the timestamp checking on their side

        _validateRecipientMessage(bridgeData.recipientMessage);
        address inputToken = bridgeData.inputToken.toAddress();

        bool isNativeInput = inputToken.isNative();
        if (!isNativeInput) {
            ERC20(inputToken).safeApprove(address(v3spokePool), bridgeData.inputAmount);
        } else {
            // for bridging native token in across, inputToken will be WETH and pass in amount via msg.value
            inputToken = address(WETH);
        }

        _callV3SpokePool(
            isNativeInput,
            IAcrossV3SpokePool.DepositV3Param({
                depositor: bridgeData.refundRecipient,
                recipient: recipient,
                inputToken: inputToken,
                outputToken: bridgeData.outputToken.toAddress(),
                inputAmount: bridgeData.inputAmount,
                outputAmount: bridgeData.outputAmount,
                destinationChainId: bridgeData.destinationChainId,
                exclusiveRelayer: acrossData.exclusiveRelayer,
                quoteTimestamp: acrossData.quoteTimestamp,
                fillDeadline: acrossData.fillDeadline,
                exclusivityDeadline: acrossData.exclusivityDeadline,
                // include orderId so handleV3AcrossMessage can emit the orderId
                message: abi.encode(orderId, bridgeData.recipientMessage)
            })
        );

        if (!isNativeInput && ERC20(inputToken).allowance(address(this), address(v3spokePool)) > 0) {
            // safe practice: reset approval to 0 after swap
            // the return value of the call is not checked, because it can be a non-standard ERC20 token like BNB on ETH
            inputToken.call(abi.encodeWithSignature("approve(address,uint256)", address(v3spokePool), 0));
        }

        emit BridgeStarted(
            orderId,
            inputToken.toBytes32(),
            bridgeData.outputToken,
            bridgeData.inputAmount,
            bridgeData.outputAmount,
            bridgeData.destinationChainId
        );
    }

    /// @notice called by the Across V3SpokePool contract only when message.length>0
    /// @dev Relayer will call v3SpokePool->AcrossAdapter and token will be sent to the contract.
    /// For swap->bridge case, this function might not be called if we bridge to recipient directly instead of AcrossAdapter.
    ///   to discuss if we want to purposely add a sweep command at the end so this function will be called always
    /// @param tokenSent token received by this contract
    /// @param amount amount of token received
    /// @param * relayer (not used), address of relayer executing this transaction
    /// @param message message from the source chain
    function handleV3AcrossMessage(address tokenSent, uint256 amount, address, bytes memory message)
        external
        nonReentrant
        whenNotPaused
    {
        if (msg.sender != address(v3spokePool)) revert NotV3SpokePool();

        (bytes32 orderId, PCSCommand[] memory pcsCommands, address fallbackReceiver) =
            _decodeMessageWithOrderId(message);

        (bool success,) = address(this).call(abi.encodeCall(this.executeCommands, (orderId, pcsCommands)));

        // Sweep any token remaining in contract to fallback receiver
        Payments.sweep(tokenSent, fallbackReceiver, 0);

        if (!success) {
            emit BridgeFallBackExecuted(orderId, tokenSent, amount, fallbackReceiver);
        } else {
            emit BridgeSuccess(orderId);
        }
    }

    /// @dev only callable by self for try-catch setup
    function executeCommands(bytes32 orderId, PCSCommand[] memory pcsCommands) external {
        if (msg.sender != address(this)) revert NotSelf();

        dispatch(orderId, pcsCommands);
    }

    /// @dev called by the owner to pause, triggers stopped state
    function pause() external onlyOwner whenNotPaused {
        _pause();
    }

    /// @dev called by the owner to unpause, returns to normal state
    function unpause() external onlyOwner whenPaused {
        _unpause();
    }

    /// @dev when bridge is called, v3SpokePool.depositV3's recipientMessage is abi.encode(order, recipientMessage)
    ///      thus this is a helper to decode the input
    function _decodeMessageWithOrderId(bytes memory message)
        internal
        pure
        returns (bytes32, PCSCommand[] memory pcsCommands, address fallbackReceiver)
    {
        (bytes32 orderId, bytes memory recipientMessage) = abi.decode(message, (bytes32, bytes));
        (pcsCommands, fallbackReceiver) = abi.decode(recipientMessage, (PCSCommand[], address));

        return (orderId, pcsCommands, fallbackReceiver);
    }

    function _callV3SpokePool(bool isNativeInput, IAcrossV3SpokePool.DepositV3Param memory param) internal {
        // ref: https://docs.across.to/reference/selected-contract-functions#deposit-1
        v3spokePool.depositV3{value: isNativeInput ? param.inputAmount : 0}(
            param.depositor, // if bridge order expired, the token will refunded to this address on source chain
            param.recipient,
            param.inputToken,
            param.outputToken,
            param.inputAmount,
            param.outputAmount,
            param.destinationChainId,
            param.exclusiveRelayer,
            param.quoteTimestamp,
            param.fillDeadline,
            param.exclusivityDeadline,
            param.message
        );
    }

    /// @dev from source chain, validate the message that will be executed on destination chain
    function _validateRecipientMessage(bytes memory recipientMessage) internal pure {
        (PCSCommand[] memory commands, address fallbackReceiver) = abi.decode(recipientMessage, (PCSCommand[], address));

        // destination chain should not have bridge command
        for (uint256 i = 0; i < commands.length; i++) {
            if (commands[i].command == Commands.BRIDGE) revert BridgeCommandNotAllowed();
        }

        if (fallbackReceiver == address(0)) revert AddressZero();
    }

    /// @notice Receive native asset directly.
    receive() external payable {}
}
