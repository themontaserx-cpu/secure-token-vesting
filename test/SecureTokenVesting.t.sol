// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SecureTokenVesting} from "../src/SecureTokenVesting.sol";

contract MockERC20 is ERC20 {
    constructor() ERC20("Mock Token", "MOCK") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract SecureTokenVestingTest is Test {
    uint64 internal constant START = 1_700_000_000;
    uint64 internal constant CLIFF_DURATION = 90 days;
    uint64 internal constant DURATION = 360 days;
    uint256 internal constant TOTAL_AMOUNT = 1_200 ether;

    MockERC20 internal token;
    SecureTokenVesting internal vesting;

    address internal owner = makeAddr("owner");
    address internal beneficiary = makeAddr("beneficiary");
    address internal attacker = makeAddr("attacker");

    function setUp() public {
        vm.warp(START);

        token = new MockERC20();
        vesting = new SecureTokenVesting(address(token), owner);

        token.mint(owner, 10_000 ether);

        vm.prank(owner);
        token.approve(address(vesting), type(uint256).max);
    }

    function _createSchedule(bool revocable) internal returns (uint256 scheduleId) {
        vm.prank(owner);
        scheduleId = vesting.createSchedule(beneficiary, TOTAL_AMOUNT, START, CLIFF_DURATION, DURATION, revocable);
    }

    function test_CreateScheduleStoresDataAndFundsContract() public {
        uint256 scheduleId = _createSchedule(true);
        SecureTokenVesting.Schedule memory schedule = vesting.getSchedule(scheduleId);

        assertEq(scheduleId, 0);
        assertEq(schedule.beneficiary, beneficiary);
        assertEq(schedule.totalAmount, TOTAL_AMOUNT);
        assertEq(schedule.start, START);
        assertEq(schedule.cliff, START + CLIFF_DURATION);
        assertEq(schedule.duration, DURATION);
        assertTrue(schedule.revocable);
        assertEq(token.balanceOf(address(vesting)), TOTAL_AMOUNT);
    }

    function test_NothingIsReleasableBeforeCliff() public {
        uint256 scheduleId = _createSchedule(true);

        vm.warp(START + CLIFF_DURATION - 1);

        assertEq(vesting.vestedAmount(scheduleId), 0);
        assertEq(vesting.releasableAmount(scheduleId), 0);

        vm.prank(beneficiary);
        vm.expectRevert(SecureTokenVesting.NothingToClaim.selector);
        vesting.claim(scheduleId);
    }

    function test_BeneficiaryCanClaimQuarterAtCliff() public {
        uint256 scheduleId = _createSchedule(true);

        vm.warp(START + CLIFF_DURATION);

        assertEq(vesting.releasableAmount(scheduleId), 300 ether);

        vm.prank(beneficiary);
        uint256 claimed = vesting.claim(scheduleId);

        assertEq(claimed, 300 ether);
        assertEq(token.balanceOf(beneficiary), 300 ether);
        assertEq(vesting.releasableAmount(scheduleId), 0);
    }

    function test_SecondClaimOnlyPaysNewlyVestedAmount() public {
        uint256 scheduleId = _createSchedule(true);

        vm.warp(START + CLIFF_DURATION);
        vm.prank(beneficiary);
        vesting.claim(scheduleId);

        vm.warp(START + 180 days);
        assertEq(vesting.vestedAmount(scheduleId), 600 ether);
        assertEq(vesting.releasableAmount(scheduleId), 300 ether);

        vm.prank(beneficiary);
        uint256 claimed = vesting.claim(scheduleId);

        assertEq(claimed, 300 ether);
        assertEq(token.balanceOf(beneficiary), 600 ether);
    }

    function test_BeneficiaryCanClaimEverythingAfterDuration() public {
        uint256 scheduleId = _createSchedule(true);

        vm.warp(START + DURATION);

        vm.prank(beneficiary);
        uint256 claimed = vesting.claim(scheduleId);

        assertEq(claimed, TOTAL_AMOUNT);
        assertEq(token.balanceOf(beneficiary), TOTAL_AMOUNT);
        assertEq(token.balanceOf(address(vesting)), 0);
    }

    function test_OnlyBeneficiaryCanClaim() public {
        uint256 scheduleId = _createSchedule(true);

        vm.warp(START + DURATION);

        vm.prank(attacker);
        vm.expectRevert(SecureTokenVesting.NotBeneficiary.selector);
        vesting.claim(scheduleId);
    }

    function test_RevokeHalfwayRefundsUnvestedAndKeepsVestedClaimable() public {
        uint256 scheduleId = _createSchedule(true);
        uint256 ownerBalanceBefore = token.balanceOf(owner);

        vm.warp(START + 180 days);

        vm.prank(owner);
        uint256 refunded = vesting.revoke(scheduleId);

        assertEq(refunded, 600 ether);
        assertEq(token.balanceOf(owner), ownerBalanceBefore + 600 ether);
        assertEq(vesting.vestedAmount(scheduleId), 600 ether);
        assertEq(vesting.releasableAmount(scheduleId), 600 ether);

        vm.warp(START + DURATION);
        assertEq(vesting.vestedAmount(scheduleId), 600 ether);

        vm.prank(beneficiary);
        uint256 claimed = vesting.claim(scheduleId);

        assertEq(claimed, 600 ether);
        assertEq(token.balanceOf(beneficiary), 600 ether);
        assertEq(token.balanceOf(address(vesting)), 0);
    }

    function test_RevokeBeforeCliffRefundsEverything() public {
        uint256 scheduleId = _createSchedule(true);
        uint256 ownerBalanceBefore = token.balanceOf(owner);

        vm.warp(START + 30 days);

        vm.prank(owner);
        uint256 refunded = vesting.revoke(scheduleId);

        assertEq(refunded, TOTAL_AMOUNT);
        assertEq(token.balanceOf(owner), ownerBalanceBefore + TOTAL_AMOUNT);
        assertEq(vesting.releasableAmount(scheduleId), 0);

        vm.prank(beneficiary);
        vm.expectRevert(SecureTokenVesting.NothingToClaim.selector);
        vesting.claim(scheduleId);
    }

    function test_CannotRevokeNonRevocableSchedule() public {
        uint256 scheduleId = _createSchedule(false);

        vm.prank(owner);
        vm.expectRevert(SecureTokenVesting.NotRevocable.selector);
        vesting.revoke(scheduleId);
    }

    function test_CannotRevokeTwice() public {
        uint256 scheduleId = _createSchedule(true);

        vm.prank(owner);
        vesting.revoke(scheduleId);

        vm.prank(owner);
        vm.expectRevert(SecureTokenVesting.AlreadyRevoked.selector);
        vesting.revoke(scheduleId);
    }

    function test_OnlyOwnerCanCreateSchedule() public {
        vm.prank(attacker);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, attacker));
        vesting.createSchedule(beneficiary, TOTAL_AMOUNT, START, CLIFF_DURATION, DURATION, true);
    }

    function test_CreateScheduleRejectsInvalidInputs() public {
        vm.startPrank(owner);

        vm.expectRevert(SecureTokenVesting.ZeroAddress.selector);
        vesting.createSchedule(address(0), TOTAL_AMOUNT, START, CLIFF_DURATION, DURATION, true);

        vm.expectRevert(SecureTokenVesting.ZeroAmount.selector);
        vesting.createSchedule(beneficiary, 0, START, CLIFF_DURATION, DURATION, true);

        vm.expectRevert(SecureTokenVesting.InvalidDuration.selector);
        vesting.createSchedule(beneficiary, TOTAL_AMOUNT, START, 0, 0, true);

        vm.expectRevert(SecureTokenVesting.InvalidCliff.selector);
        vesting.createSchedule(beneficiary, TOTAL_AMOUNT, START, DURATION + 1, DURATION, true);

        vm.stopPrank();
    }

    function test_UnknownScheduleReverts() public {
        vm.expectRevert(SecureTokenVesting.ScheduleNotFound.selector);
        vesting.getSchedule(999);

        vm.expectRevert(SecureTokenVesting.ScheduleNotFound.selector);
        vesting.vestedAmount(999);
    }

    function testFuzz_VestedAmountNeverExceedsTotal(uint256 elapsed) public {
        uint256 scheduleId = _createSchedule(true);
        elapsed = bound(elapsed, 0, 720 days);

        vm.warp(START + elapsed);

        uint256 vested = vesting.vestedAmount(scheduleId);
        assertLe(vested, TOTAL_AMOUNT);
        assertEq(vesting.releasableAmount(scheduleId), vested);

        if (elapsed < CLIFF_DURATION) {
            assertEq(vested, 0);
        }
        if (elapsed >= DURATION) {
            assertEq(vested, TOTAL_AMOUNT);
        }
    }
}
