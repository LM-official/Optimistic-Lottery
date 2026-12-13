# PaidLottery.sol — Paid Lottery: Beginner's Guide
Part 2 adds ETH payments to the optimistic commit–reveal lottery. This guide follows the money through entry fees, reveal bonds, complaint rewards, round settlement and withdrawals. The [corrected Part 1 guide](lottery_after_guide.md) explains the phase and participation rules that this contract carries forward.

The examples are worked from the contract source. The [Part 2 Echidna guide](echidna_part2_guide.md) explains the payment properties and records the observed campaign results. [PaidLottery.sol](../src/part2/PaidLottery.sol)

## 1. What changes in Part 2?
| Action | Who can do it | Effect on ETH |
|---|---|---|
| `startLottery()` | Anyone while the lottery is idle | Starts the next round. Existing withdrawal credits carry over. |
| `commit(bytes32 y)` | An address committing for the first time in Commit | Pays exactly 0.1 ETH into the prize pot. |
| `reveal(uint256 rev)` | A committer opening for the first time in Reveal | Deposits a separate 0.02 ETH bond. |
| `complain(address usr)` | Any caller in Complain who identifies a previously unchallenged incorrect opening | Credits 0.01 ETH plus a capped gas refund from the challenged participant's bond. |
| `resolve(uint256 rev)` | A challenged participant supplying the correct opening in Resolve | Corrects the opening and clears the complaint. The reward stays credited. |
| `endLottery()` | Anyone once the active round reaches End | Credits the prize or refunds the fees, then credits the remaining reveal bonds. |
| `withdraw()` | Any address with a positive credit, in any phase or while idle | Transfers the caller's full credit as ETH. |

The 4 timed windows begin at `startTime` and last 1 `period` each. The constructor requires a positive `uint64` period. The `during` modifier checks that the round is active and that the timestamp is inside the half-open interval for the action.

```solidity
constructor(uint64 p) {
    require(p > 0);
    period = p;
}

modifier during(uint64 begin, uint64 end) {
    require(active && block.timestamp >= begin && block.timestamp < end);
    _;
}
```

```text
Idle -- startLottery() --> Commit --> Reveal --> Complain --> Resolve --> End
                             t         t+p         t+2p        t+3p       t+4p
```

Here `t` is the round's start time and `p` is the phase duration. The round closes when someone calls `endLottery()` successfully.

## 2. Entry fees, bonds and credits
```solidity
uint256 internal constant ENTRY = 0.1 ether;
uint256 internal constant COMPENSATION = 0.01 ether;
uint256 internal constant GAS_RESERVE = 0.01 ether;
uint256 internal constant BOND = COMPENSATION + GAS_RESERVE;
```

Solidity expresses the amounts in wei internally. For example, `0.1 ether` is the integer 100,000,000,000,000,000 wei.

```solidity
mapping(address => uint256) internal credit;
uint256 internal pot;

struct Participant {
    bytes32 commitment;
    uint256 opening;
    bool committed;
    bool opened;
    bool complained;
    uint256 bond;
}

mapping(address => Participant) internal participants;
```

| State | Meaning |
|---|---|
| `pot` | All accepted entry fees for the current round. |
| `participants[addr].bond` | The part of an address's reveal deposit still held for the round. |
| `credit[addr]` | ETH that the address can withdraw. Rewards, prizes and refunds accumulate here, including across rounds. |

The pot, bonds and credits are bookkeeping inside a single contract balance. With the ETH flows modeled by the harness, the balance equals the pot + all remaining bonds + all outstanding credits. A complaint moves an amount from a bond to a credit. The ETH leaves the contract when the credit holder withdraws it.

The separate bond lets the contract charge the participant responsible for an incorrect opening while keeping every 0.1 ETH entry fee available for the prize. The bond covers 1 compensation payment and the maximum gas refund.

## 3. `startLottery()` — begin a new round
```solidity
function startLottery() external {
    require(!active);
    for (uint256 i = 0; i < committers.length; i++) {
        address player = committers[i];
        delete participants[player];
    }
    delete committers;
    delete revealed;
    compCount = 0;
    winner = address(0);

    require(block.timestamp <= type(uint64).max);
    startTime = uint64(block.timestamp);
    revealTime = startTime + period;
    complainTime = revealTime + period;
    resolveTime = complainTime + period;
    endTime = resolveTime + period;
    active = true;
}
```

`require(!active)` limits starting to the idle state. The contract deletes the previous round's `Participant` records using the `committers` array, including records for addresses that never revealed. It clears both participant arrays, resets `compCount` and `winner`, and calculates the new deadlines. It checks that `block.timestamp` fits in `uint64` before casting and uses checked `uint64` addition for the deadlines.

The previous round's `endLottery()` has already cleared the pot and moved each remaining bond to credit. The credit mapping belongs to the addresses across rounds. A player can claim a previous prize or refund after the next round starts.

## 4. `commit()` and `reveal()` — 2 payable calls
### 4.1 Commit and pay the entry fee
```solidity
function commit(bytes32 y) external payable during(startTime, revealTime) {
    Participant storage player = participants[msg.sender];
    require(!player.committed && msg.value == ENTRY);
    pot += ENTRY;
    player.committed = true;
    player.commitment = y;
    committers.push(msg.sender);
}
```

`payable` allows ETH to accompany the call. `msg.value` is the exact amount sent with it. Both an underpayment and an overpayment revert, as does a second commitment in the same round. The participant normally computes `keccak256(abi.encode(secret))` off-chain and supplies only the resulting hash as `y`.

### 4.2 Reveal and deposit the bond
```solidity
function reveal(uint256 rev) external payable during(revealTime, complainTime) {
    Participant storage player = participants[msg.sender];
    require(player.committed && !player.opened && msg.value == BOND);
    player.bond = BOND;
    player.opened = true;
    player.opening = rev;
    revealed.push(msg.sender);
}
```

Only the address that committed can reveal for itself. Its first reveal must include exactly 0.02 ETH. The contract records the supplied number and places the address at the end of `revealed`, which determines the order used in the draw. Optimistic verification defers the hash check to a complaint.

An address that commits and never reveals has paid the entry fee and posted no bond. Its fee still contributes to a successful round's prize. It gets an entry refund if the round closes without a winner.

## 5. `complain()` and `resolve()` — charge and correct an incorrect opening
### 5.1 Validate the complaint before crediting the reward
```solidity
function complain(address usr) external during(complainTime, resolveTime) {
    uint256 initialGas = gasleft();

    Participant storage player = participants[usr];
    require(player.opened && !player.complained);
    require(keccak256(abi.encode(player.opening)) != player.commitment);
    player.complained = true;
    compCount++;

    player.bond -= COMPENSATION;
    credit[msg.sender] += COMPENSATION;
    uint256 units = initialGas - gasleft();
    uint256 gasRefund = tx.gasprice > GAS_RESERVE / units ? GAS_RESERVE : units * tx.gasprice;
    player.bond -= gasRefund;
    credit[msg.sender] += gasRefund;
}
```

Any caller can challenge an opening, including an address that never entered the lottery. During Complain, `complain(usr)` requires that the target has opened, has no complaint pending and has a stored opening whose hash differs from the original commitment. When these checks pass, the contract sets `player.complained` and increases `compCount`.

The contract deducts compensation and the gas refund from the bond of `usr` and credits the caller. A second complaint about the same opening during the complaint window reverts. The participant can clear the complaint only in the following Resolve window.

### 5.2 How the gas refund is calculated
`initialGas` is read at the beginning of the function body, after the phase guard. The second reading comes after validation, complaint bookkeeping and the fixed compensation credit. The difference measures those operations. The calculation excludes intrinsic transaction gas, the phase guard and the work after the second reading, including the final refund credit.

The refund is the smaller of measured gas units times `tx.gasprice` and 0.01 ETH. The code checks the cap using division before multiplying, so it avoids an overflowing multiplication if the product would exceed the reserve. At 0 gas price, the caller receives the fixed compensation alone.

For example, 60,000 measured gas units at 50 gwei cost 0.003 ETH. The caller earns 0.013 ETH in total, leaving 0.007 ETH of the original 0.02 ETH bond. The assignment asks for the complaint gas fee to be reimbursed. The implementation reimburses a measured portion of the call and caps the amount at the reserve. [Part 2 requirements](assignment.md#part-2-group-of-2)

### 5.3 Resolve the complaint
```solidity
function resolve(uint256 rev) external during(resolveTime, endTime) {
    Participant storage player = participants[msg.sender];
    require(player.complained);
    require(keccak256(abi.encode(rev)) == player.commitment);
    player.opening = rev;
    player.complained = false;
    compCount--;
}
```

During Resolve, the challenged address can submit a number whose hash matches its original commitment. A successful `resolve()` updates its opening, clears its complaint flag and decrements `compCount`. The correction lets the participant stay eligible for a draw if all complaints are resolved. It leaves the earlier reward with the complainant and the reduced bond with the round.

## 6. `endLottery()` — settle the round
```solidity
function endLottery() external {
    require(active && block.timestamp >= endTime);
    uint256 count = revealed.length;

    if (count == 0 || compCount != 0) {
        for (uint256 i = 0; i < committers.length; i++) {
            credit[committers[i]] += ENTRY;
        }
    } else {
        uint256 index = 0;
        for (uint256 i = 0; i < count; i++) {
            index = addmod(index, participants[revealed[i]].opening, count);
        }
        winner = revealed[index];
        credit[winner] += pot;
    }

    for (uint256 i = 0; i < count; i++) {
        address player = revealed[i];
        credit[player] += participants[player].bond;
        participants[player].bond = 0;
    }
    pot = 0;
    active = false;
}
```

Once `block.timestamp >= endTime`, anyone can close an active round. The outcome depends on the number of revealers and the complaint count.

| Outcome | Winner | Entry fees | Reveal bonds |
|---|---|---|---|
| No openings | `address(0)` | Credit 0.1 ETH to every committer. | No bonds were posted. |
| At least 1 unresolved complaint | `address(0)` | Credit 0.1 ETH to every committer. | Credit each revealer's remaining bond. |
| At least 1 opening and all complaints resolved | Address at the winning index | Credit the full pot to the winner. | Credit each revealer's remaining bond, including the winner's. |

For a draw, the contract computes the sum of the stored openings modulo the number of **revealers**. It accumulates the index with `addmod` so large openings cannot overflow an ordinary sum. The prize is 0.1 ETH times the number of **committers**, because every accepted entry fee went into the pot.

After settlement, each posted bond has been zeroed, the pot is 0 and the round is idle. The result remains in storage until the next `startLottery()`. Since settlement writes credits, it can complete without calling the recipients' addresses.

## 7. `withdraw()` — claim a credit
```solidity
function withdraw() external {
    uint256 amount = credit[msg.sender];
    require(amount != 0);
    credit[msg.sender] = 0;
    (bool paid,) = payable(msg.sender).call{value: amount}("");
    require(paid);
}
```

This is a **pull payment**. The caller chooses when to claim, and the function sends its entire accumulated credit. It follows checks–effects–interactions by verifying the amount, setting the credit to 0 and then making the external call. A reentrant withdrawal cannot collect the same credit again. If the recipient rejects the transfer, `require(paid)` reverts the call and restores the credit.

## 8. Worked example
Alice, Bob and Carol each pay 0.1 ETH to commit. Alice reveals 4, then Bob initially reveals 8 even though he committed to 7. They each post a bond. Carol skips Reveal.

1. The pot is 0.30 ETH and the 2 bonds total 0.04 ETH.
2. Dana challenges Bob. Using the example refund of 0.003 ETH, Dana receives a credit of 0.013 ETH and Bob's remaining bond is 0.007 ETH.
3. Bob resolves with 7. The reveal order is still `[Alice, Bob]`. The result is `(4 + 7) % 2 = 1`, so Bob wins.
4. At finalization, the 0.34 ETH deposited is accounted for by the following credits, assuming nobody has withdrawn yet.

| Address | Credit | Reason |
|---|---:|---|
| Alice | 0.020 ETH | Full bond refund |
| Bob | 0.307 ETH | Prize plus remaining bond |
| Carol | 0 ETH | Her entry fee is in the prize |
| Dana | 0.013 ETH | Complaint compensation plus gas refund |

If Bob leaves the complaint unresolved, there is no draw. Alice, Bob and Carol each receive a 0.1 ETH entry refund. Alice and Bob still receive 0.020 ETH and 0.007 ETH in bond refunds respectively, and Dana retains her 0.013 ETH credit.

## 9. Remaining assumptions
- **Optimistic checking.** Incorrect openings can remain in the draw when nobody challenges them. The bond funds accepted complaints, and the winner rule still depends on which participants reveal.
- **Gas and liveness.** Finalization loops over revealers and may also loop over every committer for refunds. The next start loops over earlier committers for cleanup. The cost of these operations grows with participation.
- **Withdrawal recipients.** The contract sends credit to the same address that earned it. An address whose receiving code rejects the transfer keeps its credit and needs to accept the transfer for its withdrawal to succeed.

The paid harness checks the phase rules, complaint charges, prize and refund credits, withdrawals and the balance owed to participants. [Part 2 Echidna guide](echidna_part2_guide.md)