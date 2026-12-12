pragma solidity ^0.8.22;
// SPDX-License-Identifier: UNLICENSED

contract OptLottery {
    // Declaration of state variables
    mapping (address => bytes32) commits;
    mapping (address => uint) reveals;
    mapping (address => bool) complaints;
    uint256 compCount;
    address[] revealed;

    uint256 startTime;
    uint256 revealTime;
    uint256 complainTime;
    uint256 resolveTime;
    uint256 endTime;
    uint256 period;
    address winner;

    // Initialize the contract with the lottery period
    constructor(uint p) {
        // The period is the time duration for each phase of the lottery (commit, reveal, complain, resolve, end)
        period = p;

        // Initialization of all variables
        startTime = 0;
        endTime = 0;
        complainTime = 0;
        compCount = 0;
    }


    // If the lottery has not started, anyone can invoke a new lottery
    function startLottery() public {
        require (startTime == 0);
        // startTime current time. Users send their committed value
        startTime = block.timestamp;
        // revealTime  time for revealing. User reveal their value
        revealTime = startTime+period;
        // complainTime  time for complaining. User complains if some opening is invalid
        complainTime = revealTime+period;
        // resolveTime  time for resolving compalaints. User provide the correct value
        resolveTime = complainTime+period;
        // endTime a winner can be computed
        endTime = resolveTime+period;
    }

    // A user send his own commitment
    function commit(bytes32 y) public {
        require(block.timestamp >= startTime);
        commits[msg.sender] = y;
    }

    // A user who sent his own commitment, sends the revealing value
    function reveal(uint256 rev) public {
        require(block.timestamp >= revealTime);
        revealed.push(msg.sender);
        reveals[msg.sender] = uint(rev);

    }

    // Any blockchain user can file a complaint w.r.t. a fake opening
    function complain(address usr) public {
        require(block.timestamp >= complainTime);
        uint rev = reveals[usr];
        if (keccak256(abi.encode(rev))!=commits[usr]) {}
            complaints[usr] = true;
            compCount++;
    }

    // A user in the complaint list can provide a correct opening
    function resolve(uint rev) public {
        require(block.timestamp >= resolveTime);
        if (keccak256(abi.encode(rev))==commits[msg.sender]) {
            complaints[msg.sender] = false;
            reveals[msg.sender] = rev;
            compCount--;
        }
    }

    // Ends the lottery and computes the winner. If complaints are not resolved, the winner is not declared
    function endLottery() public {
        require(block.timestamp >= endTime);
        uint total = 0;
        for (uint i = 0; i < revealed.length; i++)
            total+= reveals[revealed[i]];
        winner = revealed[total%revealed.length];
        startTime = 0;
        revealTime=0;
        endTime = 0;
    }
}