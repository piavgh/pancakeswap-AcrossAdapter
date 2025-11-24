// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PCSCommand} from "./libraries/PCSOrder.sol";
import {Commands} from "./libraries/Commands.sol";
import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";
import {LibAddress} from "./libraries/LibAddress.sol";
import {IBridgeAdapter, BridgeData} from "./interfaces/IBridgeAdapter.sol";
import {IDispatcher} from "./interfaces/IDispatcher.sol";
import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {SwapData} from "./interfaces/ISwapAdapter.sol";
import {Payments} from "./libraries/Payments.sol";
import {Constants} from "./libraries/Constants.sol";

abstract contract Dispatcher is IDispatcher, Ownable2Step, Payments {
    using SafeTransferLib for ERC20;
    using LibAddress for bytes32;

    error DisallowCombination();

    // keccak256(abi.encode(address target, bytes4 selector)) => bool
    mapping(bytes32 => bool) swapFunctionWhitelisted;
    mapping(address => bool) public isBridgeAdapterWhitelisted;

    constructor(address owner, address weth) Ownable(owner) Payments(weth) {}

    function dispatch(bytes32 orderId, PCSCommand[] memory pcsCommands) internal {
        _validateCommands(pcsCommands);

        for (uint8 i = 0; i < pcsCommands.length; i++) {
            PCSCommand memory pcsCommand = pcsCommands[i];

            // 0x00 to 0x02
            if (pcsCommand.command < Commands.TRANSFER) {
                if (pcsCommand.command == Commands.SWAP) {
                    // swap related logic
                    SwapData memory swapData = abi.decode(pcsCommand.commandData, (SwapData));
                    if (!isSwapFunctionWhitelisted(swapData.target, swapData.input)) {
                        revert SwapFunctionNotWhitelisted();
                    }

                    uint256 inputAmount = swapData.inputAmount;
                    address inputToken = swapData.inputToken;

                    bool success;
                    if (inputToken != Constants.ETH) {
                        // this check prevent approve from  failing or using only a portion of the funds
                        // since we cannot update the amount in swapData.input
                        if (inputAmount == Constants.CONTRACT_BALANCE && !swapData.shouldTransferTokensBeforeSwap) {
                            revert DisallowCombination();
                        }

                        if (inputAmount == Constants.CONTRACT_BALANCE) {
                            inputAmount = ERC20(inputToken).balanceOf(address(this));
                        }
                        // if inputToken is native, it will be sent with the transaction
                        if (swapData.shouldTransferTokensBeforeSwap) {
                            ERC20(inputToken).safeTransfer(swapData.target, inputAmount);
                        } else {
                            ERC20(inputToken).safeApprove(swapData.target, inputAmount);
                        }

                        (success,) = swapData.target.call(swapData.input);

                        if (
                            !swapData.shouldTransferTokensBeforeSwap
                                && ERC20(inputToken).allowance(address(this), swapData.target) > 0
                        ) {
                            // safe practice: reset approval to 0 after swap
                            // the return value of the call is not checked, because it can be a non-standard ERC20 token like BNB on ETH
                            inputToken.call(abi.encodeWithSignature("approve(address,uint256)", swapData.target, 0));
                        }
                    } else {
                        // no need to check disallow combination since we always transfer native token to target
                        if (inputAmount == Constants.CONTRACT_BALANCE) {
                            inputAmount = address(this).balance;
                        }
                        (success,) = swapData.target.call{value: inputAmount}(swapData.input);
                    }

                    if (!success) revert FailSwapCall(orderId, swapData.target);
                } else if (pcsCommand.command == Commands.BRIDGE) {
                    // bridge related logic
                    (BridgeData memory bridgeData) = abi.decode(pcsCommand.commandData, (BridgeData));
                    address bridgeAdapter = bridgeData.target;

                    if (!isBridgeAdapterWhitelisted[bridgeAdapter]) {
                        revert BridgeAdapterNotWhitelisted();
                    }

                    address inputToken = bridgeData.inputToken.toAddress();
                    if (inputToken == Constants.ETH) {
                        
                        uint256 inputBalance = address(this).balance;
                        if (inputBalance < bridgeData.inputAmount) {
                            revert InsufficientBridgeInputBalance();
                        }

                        // set the output amount in proportion to the actual input amount
                        if (inputBalance != bridgeData.inputAmount) {
                            bridgeData.outputAmount = (bridgeData.outputAmount * inputBalance) / bridgeData.inputAmount;
                        }

                        // set input amount to the balance in contract, this can happen when user swap->bridge
                        // and it can result in more token balance in contract, so bridge as much as possible
                        bridgeData.inputAmount = inputBalance;
                        IBridgeAdapter(bridgeAdapter).bridge{value: bridgeData.inputAmount}(orderId, bridgeData);
                    } else {
                        uint256 inputBalance = ERC20(inputToken).balanceOf(address(this));
                        if (inputBalance < bridgeData.inputAmount) {
                            revert InsufficientBridgeInputBalance();
                        }

                        // set the output amount in proportion to the actual input amount
                        if (inputBalance != bridgeData.inputAmount) {
                            bridgeData.outputAmount = (bridgeData.outputAmount * inputBalance) / bridgeData.inputAmount;
                        }

                        // set input amount to the balance in contract, this can happen when user swap->bridge
                        // and it can result in more token balance in contract, so bridge as much as possible
                        bridgeData.inputAmount = inputBalance;

                        // bridgeAdapter expect token to be transferred over first
                        ERC20(inputToken).safeTransfer(bridgeAdapter, bridgeData.inputAmount);
                        IBridgeAdapter(bridgeAdapter).bridge(orderId, bridgeData);
                    }
                } else if (pcsCommand.command == Commands.SWEEP) {
                    (address token, address recipient, uint256 amountMinimum) =
                        abi.decode(pcsCommand.commandData, (address, address, uint256));
                    Payments.sweep(token, map(recipient), amountMinimum);
                } else {
                    revert CommandNotSupported(pcsCommand.command);
                }
            } else {
                // 0x03 to 0x05
                if (pcsCommand.command == Commands.UNWRAP_WETH) {
                    (address recipient, uint256 amountMinimum) = abi.decode(pcsCommand.commandData, (address, uint256));
                    Payments.unwrapWETH(map(recipient), amountMinimum);
                } else if (pcsCommand.command == Commands.WRAP_ETH) {
                    (address recipient, uint256 amount) = abi.decode(pcsCommand.commandData, (address, uint256));
                    Payments.wrapETH(map(recipient), amount);
                } else if (pcsCommand.command == Commands.TRANSFER) {
                    (address token, address recipient, uint256 amount) =
                        abi.decode(pcsCommand.commandData, (address, address, uint256));
                    Payments.pay(token, map(recipient), amount);
                } else {
                    revert CommandNotSupported(pcsCommand.command);
                }
            }
        }
    }

    /// @notice Checks if a swap target address and function selector are whitelisted.
    /// @param target The target address
    /// @param input The input data to call, will extract the first 4 bytes to get the selector
    /// @return bool Returns true if the target address and function selector are whitelisted, false otherwise.
    function isSwapFunctionWhitelisted(address target, bytes memory input) public view returns (bool) {
        bytes4 selector;
        assembly {
            selector := mload(add(input, 32)) // Load 4 bytes from memory
        }
        return swapFunctionWhitelisted[keccak256(abi.encode(target, selector))];
    }

    /// @notice Checks if a swap target address and function selector are whitelisted.
    /// @param target The target address
    /// @param selector The function selector
    /// @return bool Returns true if the target address and function selector are whitelisted, false otherwise.
    function isSwapFunctionWhitelisted(address target, bytes4 selector) public view returns (bool) {
        return swapFunctionWhitelisted[keccak256(abi.encode(target, selector))];
    }

    /// @notice Sets the whitelist status for a swap target address and function selector.
    function setSwapFunctionWhitelist(address target, bytes4 selector, bool status) external onlyOwner {
        if (target == address(0)) revert AddressZero();

        // blacklist 4 selector: 0x23b872dd: IERC20.transferFrom, 0x095ea7b3: IERC20.approve, 0x39509351 IERC20.increaseAllowance, 0x2da334b5 IBridgeAdapter.bridge
        if (selector == 0x23b872dd || selector == 0x095ea7b3 || selector == 0x39509351 || selector == 0x2da334b5) {
            revert InvalidWhitelistSelector();
        }

        swapFunctionWhitelisted[keccak256(abi.encode(target, selector))] = status;

        emit SetSwapFunctionWhitelist(target, selector, status);
    }

    function setBridgeAdapterWhitelist(address target, bool status) external onlyOwner {
        if (target == address(0)) revert AddressZero();

        isBridgeAdapterWhitelisted[target] = status;

        emit SetBridgeAdapterWhitelist(target, status);
    }

    /// @notice Calculates the recipient address for a command
    /// @param recipient The recipient or recipient-flag for the command
    /// @return output The resultant recipient for the command
    function map(address recipient) internal view returns (address) {
        if (recipient == Constants.MSG_SENDER) {
            return msg.sender;
        } else if (recipient == Constants.ADDRESS_THIS) {
            return address(this);
        } else {
            return recipient;
        }
    }

    /// @dev override this function to add custom validation logic for commands
    function _validateCommands(PCSCommand[] memory pcsCommands) internal virtual {}
}
