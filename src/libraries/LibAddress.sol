/// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title LibAddress
/// @notice Utility method for address
library LibAddress {
    error InvalidBytes32Address();

    function toAddress(bytes32 _bytes32) internal pure returns (address) {
        if (uint256(_bytes32) >> 160 != 0) {
            revert InvalidBytes32Address();
        }
        return address(uint160(uint256(_bytes32)));
    }

    function toBytes32(address _address) internal pure returns (bytes32) {
        return bytes32(uint256(uint160(_address)));
    }

    function isNative(address _address) internal pure returns (bool) {
        return _address == address(0);
    }
}
