// SPDX-License-Identifier: MIT AND Apache-2.0
pragma solidity 0.8.23;

contract Counter {
    uint256 public count;

    function setCount(uint256 newCount) external {
        count = newCount;
    }
}