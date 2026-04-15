// SPDX-License-Identifier: MIT AND Apache-2.0
pragma solidity 0.8.23;

import { IERC1155Receiver } from "@openzeppelin/contracts/token/ERC1155/IERC1155Receiver.sol";

contract BasicERC1155 {
    mapping(address account => mapping(uint256 id => uint256 balance)) private _balances;

    function mint(address to, uint256 id, uint256 value, bytes memory data) external {
        _balances[to][id] += value;

        if (to.code.length != 0) {
            bytes4 result = IERC1155Receiver(to).onERC1155Received(msg.sender, address(0), id, value, data);
            require(result == IERC1155Receiver.onERC1155Received.selector, "ERC1155: unsafe recipient");
        }
    }

    function balanceOf(address account, uint256 id) external view returns (uint256) {
        return _balances[account][id];
    }
}