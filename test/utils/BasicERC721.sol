// SPDX-License-Identifier: MIT AND Apache-2.0
pragma solidity 0.8.23;

import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";

contract BasicERC721 {
    string public name;
    string public symbol;
    uint256 public nextTokenId;

    mapping(uint256 tokenId => address owner) private _owners;

    constructor(string memory _name, string memory _symbol) {
        name = _name;
        symbol = _symbol;
    }

    function mint(address to) external returns (uint256 tokenId_) {
        tokenId_ = nextTokenId++;
        _owners[tokenId_] = to;
    }

    function ownerOf(uint256 tokenId) external view returns (address) {
        return _owners[tokenId];
    }

    function safeTransferFrom(address from, address to, uint256 tokenId) external {
        require(_owners[tokenId] == from, "ERC721: wrong owner");
        require(msg.sender == from, "ERC721: unauthorized");

        _owners[tokenId] = to;

        if (to.code.length != 0) {
            bytes4 result = IERC721Receiver(to).onERC721Received(msg.sender, from, tokenId, "");
            require(result == IERC721Receiver.onERC721Received.selector, "ERC721: unsafe recipient");
        }
    }
}