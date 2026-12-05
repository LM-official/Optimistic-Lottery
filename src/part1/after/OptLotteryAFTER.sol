pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

contract OptLottery {
    // Declaration of state variables
    struct Participant {
        bytes32 commitment;
        uint256 opening;
        bool committed;
        bool opened;
        bool complained;
    }
    mapping(address => Participant) internal participants;
    address[] private committers; // Used for clearing the previous round
    address[] internal revealed;  // Used for computing the winner
    uint256 internal compCount;   // Number of complaints in the current round

    uint64 internal immutable period;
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
    function startLottery() public {
        require(!active);
        // Clear the previous round for every user who committed, including those who never revealed
        for (uint256 i = 0; i < committers.length; i++) {
            address player = committers[i];
            delete participants[player];
        }
        delete committers;
        delete revealed;
        compCount = 0;
        winner = address(0); // default winner address (dummy player)

        // Users can send their commitments from this time
        // Ensure that the current timestamp fits in a uint64 to avoid overflow
        require(block.timestamp <= type(uint64).max);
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
    function commit(bytes32 y) public during(startTime, revealTime) {
        Participant storage player = participants[msg.sender];
        // Can commit only once per round
        require(!player.committed);
        // Update commmit status variables
        player.committed = true;
        player.commitment = y;
        committers.push(msg.sender); 
    }

    // A user who sent a commitment can reveal a value once. Its hash is checked only if someone complains
    function reveal(uint256 rev) public during(revealTime, complainTime) {
        Participant storage player = participants[msg.sender];
        // Can reveal only if committed and not yet opened
        require(player.committed && !player.opened);
        player.opened = true;
        player.opening = rev;
        revealed.push(msg.sender);
    }

    // Any user can challenge an incorrect opening. Each opening can be challenged only once
    function complain(address usr) public during(complainTime, resolveTime) {
        Participant storage player = participants[usr];
        // Can complain only if the user opened and has not been complained yet
        require(player.opened && !player.complained);
        // Verify that the opening is incorrect by comparing the hash of the revealed value with the commitment
        require(keccak256(abi.encode(player.opening)) != player.commitment);
        player.complained = true;
        compCount++;
    }

    // The user whose opening was challenged can clear the complaint by providing the correct value
    function resolve(uint256 rev) public during(resolveTime, endTime) {
        Participant storage player = participants[msg.sender];
        // The user can resolve only if they have been complained about
        require(player.complained);
        // Verify that the provided value matches the commitment
        require(keccak256(abi.encode(rev)) == player.commitment);
        player.opening = rev;
        player.complained = false;
        compCount--;
    }

    // Close the lottery. An empty round or a round with unresolved complaints ends without a winner
    function endLottery() public {
        // The lottery can be closed only if it is active and the end time has been reached
        require(active && block.timestamp >= endTime);
        uint256 count = revealed.length; // Player count based on revealed values
        
        // If there are revealed values and no unresolved complaints, compute the winner
        // Else the winner remains the default address (dummy player)
        if (count > 0 && compCount == 0) {
            uint256 index = 0;
            // Add the openings modulo the number of revealers to avoid overflow
            for (uint256 i = 0; i < count; i++) {
                index = addmod(index, participants[revealed[i]].opening, count); // += value % mod
            }
            // Getting the winner based on the sum of revealed values modulo the number of revealers
            winner = revealed[index];
        }
        active = false;
    }
}