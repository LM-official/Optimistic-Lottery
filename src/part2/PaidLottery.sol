pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

contract PaidLottery {
    // Declaration of state variables

    uint256 internal constant ENTRY = 0.1 ether;                 // Entry fee for committing
    uint256 internal constant COMPENSATION = 0.01 ether;         // Compensation for a valid complaint
    uint256 internal constant GAS_RESERVE = 0.01 ether;          // Maximum complaint gas refund
    uint256 internal constant BOND = COMPENSATION + GAS_RESERVE; // Bond required to reveal

    // Track the credit balance available for each address to withdraw
    mapping(address => uint256) internal credit;
    // Hold the entry fees for the current round
    uint256 internal pot;

    // Store each participant's commitment, opening, status flags, and remaining bond
    struct Participant {
        bytes32 commitment;
        uint256 opening;
        bool committed;
        bool opened;
        bool complained;
        uint256 bond;
    }

    // Map addresses to their participant records
    mapping(address => Participant) internal participants;
    address[] private committers; // Track committers for round cleanup and entry fee refunds
    address[] internal revealed;  // Track reveal order for the draw and bond refunds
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

    // A user can send one commitment per round by paying the entry fee
    function commit(bytes32 y) external payable during(startTime, revealTime) {
        Participant storage player = participants[msg.sender];
        // Require that the user has yet to commit this round and pays exactly ENTRY
        require(!player.committed && msg.value == ENTRY);
        // Add the entry fee to the pot
        pot += ENTRY;
        // Record the commitment and track the committer
        player.committed = true;
        player.commitment = y;
        committers.push(msg.sender);
    }

    // A user who sent a commitment can reveal a value once by depositing the bond
    // The opening is checked against the commitment only if someone complains
    function reveal(uint256 rev) external payable during(revealTime, complainTime) {
        Participant storage player = participants[msg.sender];
        // Require a commitment that has yet to be opened and a payment of exactly BOND
        require(player.committed && !player.opened && msg.value == BOND);
        // Store the bond separately from the pot to fund complaints and refund the remaining amount
        player.bond = BOND;
        // Record the opening and track the revealer
        player.opened = true;
        player.opening = rev;
        revealed.push(msg.sender);
    }

    // Any user can challenge an incorrect opening once and receive compensation and a capped gas refund
    function complain(address usr) external during(complainTime, resolveTime) {
        // Measure the gas used for validating the complaint and crediting the compensation
        uint256 initialGas = gasleft();

        Participant storage player = participants[usr];
        // Require an opening that has yet to be challenged
        require(player.opened && !player.complained);
        // Verify that the opening is incorrect by comparing the hash of the revealed value with the commitment
        require(keccak256(abi.encode(player.opening)) != player.commitment);
        player.complained = true;
        compCount++;

        // Pay the complainant's compensation from the challenged participant's bond
        player.bond -= COMPENSATION;
        credit[msg.sender] += COMPENSATION;
        uint256 units = initialGas - gasleft();
        // Multiply gas used by the gas price to get the refund in wei, capped at GAS_RESERVE
        uint256 gasRefund = tx.gasprice > GAS_RESERVE / units ? GAS_RESERVE : units * tx.gasprice;
        player.bond -= gasRefund; // Charge the refund to the challenged participant's bond
        credit[msg.sender] += gasRefund;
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
        uint256 count = revealed.length; // Count only participants who revealed a value

        // Leave the winner at the zero address for an empty round or unresolved complaints
        if (count == 0 || compCount != 0) {
            // Refund the entry fee to each participant who committed
            for (uint256 i = 0; i < committers.length; i++) {
                credit[committers[i]] += ENTRY;
            }
        } else {
            uint256 index = 0;
            // Add the openings modulo the number of revealers to avoid overflow
            for (uint256 i = 0; i < count; i++) {
                index = addmod(index, participants[revealed[i]].opening, count);
            }
            // Select the winner at the computed position in the reveal order
            winner = revealed[index];
            // Add the pot to the winner's credit balance
            credit[winner] += pot;
        }

        // Refund the remaining bond to each participant who revealed their value
        for (uint256 i = 0; i < count; i++) {
            address player = revealed[i];
            credit[player] += participants[player].bond;
            participants[player].bond = 0;
        }
        // Clear the pot
        pot = 0;
        // Allow a new round to start
        active = false;
    }

    // Withdraw the credit balance for the caller
    function withdraw() external {
        // Read the caller's available credit and require a non-zero balance
        uint256 amount = credit[msg.sender];
        require(amount != 0);
        // If the credit is non-zero, reset it to zero and transfer the amount to the caller
        credit[msg.sender] = 0;
        (bool paid,) = payable(msg.sender).call{value: amount}("");
        require(paid);
    }
}