// SPDX-License-Identifier: MIT
pragma solidity 0.8.23;

import { ModeCode } from "@erc7579/lib/ModeLib.sol";

interface IERC7821 {
    function execute(ModeCode mode, bytes calldata executionData) external payable;

    function supportsExecutionMode(ModeCode mode) external view returns (bool);
}