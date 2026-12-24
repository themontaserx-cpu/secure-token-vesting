// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";

/// @title SecureTokenVesting
/// @notice Holds ERC-20 tokens and releases them to beneficiaries over time.
/// @dev Each schedule has a cliff, a linear vesting period, and optional revocation.
contract SecureTokenVesting is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    struct Schedule {
        address beneficiary;
        uint64 start;
        uint64 cliff;
        uint64 duration;
        uint64 revokedAt;
        uint256 totalAmount;
        uint256 released;
        bool revocable;
        bool revoked;
    }

    IERC20 public immutable token;
    uint256 public nextScheduleId;

    mapping(uint256 scheduleId => Schedule schedule) private _schedules;

    error ZeroAddress();
    error ZeroAmount();
    error InvalidDuration();
    error InvalidCliff();
    error ScheduleNotFound();
    error NotBeneficiary();
    error NothingToClaim();
    error NotRevocable();
    error AlreadyRevoked();

    event ScheduleCreated(
        uint256 indexed scheduleId,
        address indexed beneficiary,
        uint256 totalAmount,
        uint64 start,
        uint64 cliff,
        uint64 duration,
        bool revocable
    );
    event TokensClaimed(uint256 indexed scheduleId, address indexed beneficiary, uint256 amount);
    event ScheduleRevoked(uint256 indexed scheduleId, uint256 refundedAmount);

    constructor(address token_, address initialOwner) Ownable(initialOwner) {
        if (token_ == address(0)) revert ZeroAddress();
        token = IERC20(token_);
    }

    /// @notice Creates and funds a vesting schedule.
    /// @dev The owner must approve this contract to spend `totalAmount` first.
    ///      The recorded amount is the amount actually received by this contract.
    function createSchedule(
        address beneficiary,
        uint256 totalAmount,
        uint64 start,
        uint64 cliffDuration,
        uint64 duration,
        bool revocable
    ) external nonReentrant onlyOwner returns (uint256 scheduleId) {
        if (beneficiary == address(0)) revert ZeroAddress();
        if (totalAmount == 0) revert ZeroAmount();
        if (duration == 0) revert InvalidDuration();
        if (cliffDuration > duration) revert InvalidCliff();

        uint64 cliff = start + cliffDuration;
        scheduleId = nextScheduleId++;

        _schedules[scheduleId] = Schedule({
            beneficiary: beneficiary,
            start: start,
            cliff: cliff,
            duration: duration,
            revokedAt: 0,
            totalAmount: totalAmount,
            released: 0,
            revocable: revocable,
            revoked: false
        });

        uint256 balanceBefore = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), totalAmount);
        uint256 receivedAmount = token.balanceOf(address(this)) - balanceBefore;
        if (receivedAmount == 0) revert ZeroAmount();

        _schedules[scheduleId].totalAmount = receivedAmount;

        emit ScheduleCreated(scheduleId, beneficiary, receivedAmount, start, cliff, duration, revocable);
    }

    /// @notice Returns the full data of an existing schedule.
    function getSchedule(uint256 scheduleId) external view returns (Schedule memory schedule) {
        schedule = _schedules[scheduleId];
        if (schedule.beneficiary == address(0)) revert ScheduleNotFound();
    }

    /// @notice Returns how much of a schedule has vested at the current time.
    function vestedAmount(uint256 scheduleId) public view returns (uint256) {
        Schedule memory schedule = _schedules[scheduleId];
        if (schedule.beneficiary == address(0)) revert ScheduleNotFound();
        return _vestedAmount(schedule, block.timestamp);
    }

    /// @notice Returns how much the beneficiary can claim right now.
    function releasableAmount(uint256 scheduleId) public view returns (uint256) {
        Schedule memory schedule = _schedules[scheduleId];
        if (schedule.beneficiary == address(0)) revert ScheduleNotFound();
        return _vestedAmount(schedule, block.timestamp) - schedule.released;
    }

    /// @notice Claims all currently releasable tokens for a schedule.
    function claim(uint256 scheduleId) external nonReentrant returns (uint256 amount) {
        Schedule storage schedule = _schedules[scheduleId];
        if (schedule.beneficiary == address(0)) revert ScheduleNotFound();
        if (msg.sender != schedule.beneficiary) revert NotBeneficiary();

        amount = _vestedAmount(schedule, block.timestamp) - schedule.released;
        if (amount == 0) revert NothingToClaim();

        schedule.released += amount;
        token.safeTransfer(schedule.beneficiary, amount);

        emit TokensClaimed(scheduleId, schedule.beneficiary, amount);
    }

    function _vestedAmount(Schedule memory schedule, uint256 timestamp) internal pure returns (uint256) {
        uint256 effectiveTime = schedule.revoked ? schedule.revokedAt : timestamp;

        if (effectiveTime < schedule.cliff) return 0;
        if (effectiveTime >= uint256(schedule.start) + schedule.duration) return schedule.totalAmount;

        uint256 elapsed = effectiveTime - schedule.start;
        return (schedule.totalAmount * elapsed) / schedule.duration;
    }

    /// @notice Revokes a revocable schedule and refunds the unvested tokens to the owner.
    /// @dev Tokens already vested remain claimable by the beneficiary.
    function revoke(uint256 scheduleId) external nonReentrant onlyOwner returns (uint256 refundedAmount) {
        Schedule storage schedule = _schedules[scheduleId];
        if (schedule.beneficiary == address(0)) revert ScheduleNotFound();
        if (!schedule.revocable) revert NotRevocable();
        if (schedule.revoked) revert AlreadyRevoked();

        uint256 vested = _vestedAmount(schedule, block.timestamp);
        refundedAmount = schedule.totalAmount - vested;

        schedule.revoked = true;
        schedule.revokedAt = block.timestamp.toUint64();

        if (refundedAmount > 0) {
            token.safeTransfer(owner(), refundedAmount);
        }

        emit ScheduleRevoked(scheduleId, refundedAmount);
    }
}
