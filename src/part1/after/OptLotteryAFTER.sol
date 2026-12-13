pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

contract OptLottery {
    // Declaration of state variables

    // Store each participant's commitment, opening, and status flags
    struct Participant {
        bytes32 commitment;
        uint256 opening;
        bool committed;
        bool opened;
        bool complained;
    }

    // Map addresses to their participant records
    mapping(address => Participant) internal participants;
    address[] private committers; // Track committers for round cleanup
    address[] internal revealed;  // Track reveal order for the draw
    uint256 internal compCount;   // Count unresolved complaints in the current round

    // Lottery timing and round status
    uint64 private immutable period;
    uint64 internal startTime;
    uint64 internal revealTime;
    uint64 internal complainTime;
    uint64 internal resolveTime;
    uint64 internal endTime;
    address internal winner;
    bool private active;

    // Initialize the contract with the duration of each phase
    constructor(uint64 p) {
        require(p > 0);
        period = p;
    }

    // Each phase starts at its first timestamp and ends when the next phase begins
    modifier during(uint64 begin, uint64 end) {
        require(active && block.timestamp >= begin && block.timestamp < end);
        _; // Continue execution of the function body
    }

    // Anyone can start a new lottery when the previous round has ended or before the first round
    function startLottery() external {
        // The lottery can start only when no round is active
        require(!active);
        // Clear the previous round for every user who committed, including those who never revealed
        for (uint256 i = 0; i < committers.length; i++) {
            address player = committers[i];
            delete participants[player];
        }
        delete committers;
        delete revealed;
        compCount = 0;
        winner = address(0); // The zero address represents a round without a winner

        // Ensure that the timestamp fits in a uint64 before casting
        require(block.timestamp <= type(uint64).max);
        // From startTime, users can submit commitments
        startTime = uint64(block.timestamp);
        // From revealTime, users can reveal their values
        revealTime = startTime + period;
        // From complainTime, users can complain about an incorrect opening
        complainTime = revealTime + period;
        // From resolveTime, challenged users can provide the correct opening
        resolveTime = complainTime + period;
        // The lottery can close at this time
        endTime = resolveTime + period;
        active = true;
    }

    // A user can send one commitment per round
    function commit(bytes32 y) external during(startTime, revealTime) {
        Participant storage player = participants[msg.sender];
        // Require that the user has yet to commit this round
        require(!player.committed);
        // Record the commitment and track the committer
        player.committed = true;
        player.commitment = y;
        committers.push(msg.sender);
    }

    // A user who sent a commitment can reveal a value once
    // The opening is checked against the commitment only if someone complains
    function reveal(uint256 rev) external during(revealTime, complainTime) {
        Participant storage player = participants[msg.sender];
        // Require a commitment that has yet to be opened
        require(player.committed && !player.opened);
        // Record the opening and track the revealer
        player.opened = true;
        player.opening = rev;
        revealed.push(msg.sender);
    }

    // Check and record a complaint during the complaint phase
    // Any user can challenge an incorrect opening once
    function complain(address usr) external during(complainTime, resolveTime) {
        Participant storage player = participants[usr];
        // Require an opening that has yet to be challenged
        require(player.opened && !player.complained);
        // Verify that the opening is incorrect by comparing the hash of the revealed value with the commitment
        require(keccak256(abi.encode(player.opening)) != player.commitment);
        player.complained = true;
        compCount++;
    }

    // The user whose opening was challenged can clear the complaint by providing the correct value
    function resolve(uint256 rev) external during(resolveTime, endTime) {
        Participant storage player = participants[msg.sender];
        // Require an unresolved complaint against the caller's opening
        require(player.complained);
        // Verify that the provided value matches the commitment
        require(keccak256(abi.encode(rev)) == player.commitment);
        player.opening = rev;
        player.complained = false;
        compCount--;
    }

    // Close the lottery. An empty round or a round with unresolved complaints ends without a winner
    function endLottery() external {
        // The lottery can be closed only if it is active and the end time has been reached
        require(active && block.timestamp >= endTime);
        // Allow a new round to start
        active = false;

        uint256 count = revealed.length; // Count only participants who revealed a value
        // Leave the winner at the zero address for an empty round or unresolved complaints
        if (count == 0 || compCount != 0) return;

        uint256 index = 0;
        // Add the openings modulo the number of revealers to avoid overflow
        for (uint256 i = 0; i < count; i++) {
            index = addmod(index, participants[revealed[i]].opening, count);
        }
        // Select the winner at the computed position in the reveal order
        winner = revealed[index];
    }
}