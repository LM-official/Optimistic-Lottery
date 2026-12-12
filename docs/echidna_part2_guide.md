# Echidna and `PaymentProperties.sol` — Paid Lottery: Beginner's Guide
The Part 2 harness checks the optimistic lottery rules together with the ETH flows they create. It uses 3 funded actors, a reference model and 23 Boolean properties. The [Part 1 Echidna guide](echidna_guide.md) introduces Echidna's property mode, actors and counterexamples. The [Paid Lottery guide](paid_lottery_guide.md) explains the contract's payment rules.

## 1. Files and execution
```text
project-root/
└── src/
    └── part2/
        ├── PaidLottery.sol
        ├── PaymentProperties.sol
        ├── echidna.yaml
        ├── 1.png
        └── 2.png
```

`PaymentProperties.sol` imports `./PaidLottery.sol` and inherits `PaidLottery`. Use a compiler compatible with `pragma solidity ^0.8.22` and the environment described in the [macOS setup](echidna_guide.md#1-setup-on-macos). Run the following command from the project root.

```bash
source .venv/bin/activate
echidna src/part2/PaymentProperties.sol --contract PaymentProperties --config src/part2/echidna.yaml
```

The run uses simulated ETH in Echidna's EVM. The campaign settings come from the checked-in YAML file.

```yaml
testMode: property
testLimit: 100000
seqLen: 100
maxTimeDelay: 2
maxGasprice: 500000000000
balanceContract: 1000000000000000000000
allContracts: false
filterBlacklist: false
filterFunctions:
  - "PaymentProperties.actionStart()"
  - "PaymentProperties.actionCommit(uint8,uint256,bool)"
  - "PaymentProperties.actionReveal(uint8,bool,bool)"
  - "PaymentProperties.actionComplain(uint8,uint8)"
  - "PaymentProperties.actionResolve(uint8,bool)"
  - "PaymentProperties.actionEnd()"
  - "PaymentProperties.actionWithdraw(uint8)"
```

| Option | Role in this campaign |
|---|---|
| `testMode: property` | Evaluates the Boolean functions whose names start with `echidna_`. |
| `testLimit: 100000` | Sets the campaign's call budget. |
| `seqLen: 100` | Lets Echidna explore stateful sequences of up to 100 calls. |
| `maxTimeDelay: 2` | Limits generated timestamp advances to 2 seconds, giving the fuzzer opportunities to act during each eight-second phase. |
| `maxGasprice: 500000000000` | Sets the configured maximum gas price to 500 gwei for testing the gas refund. |
| `balanceContract` | Supplies 1,000 ETH to the payable harness constructor to fund the actors. |
| `allContracts: false` | Keeps the campaign focused on the selected harness. |
| `filterBlacklist: false` and `filterFunctions` | Allowlist the 7 action wrappers so fuzzed calls update both the real lottery and the model. |

The inherited lottery functions are part of the harness ABI. Fuzzing them directly would bypass the model. Property mode evaluates the `echidna_` functions separately from the allowlisted actions. [Checked-in configuration](../src/part2/echidna.yaml)

## 2. Actors, reference state and expected outcomes
### 2.1 `PaymentActor` — sender and ETH forwarding
The constructor distributes the starting balance among 3 `PaymentActor` contracts. The last receives the remainder so no initial funding is left on the lottery. Each actor has a payable `receive()` function so it can accept withdrawals.

```text
Echidna → PaymentProperties.action… → PaymentActor.execute → inherited PaidLottery function
                                             distinct address + selected ETH value
```

```solidity
contract PaymentActor {
    address private immutable driver;

    constructor() payable {
        driver = msg.sender;
    }

    receive() external payable {}

    function execute(bytes calldata data, uint256 value, bool expected) external {
        require(msg.sender == driver);
        (bool success,) = driver.call{value: value}(data);
        require(success == expected);
    }
}
```

Only the harness can call an actor's `execute()`. The actor forwards typed calldata and the selected wei amount using `driver.call{value: value}(data)`. Inside the lottery function, `msg.sender` is the actor's address and `msg.value` is the forwarded amount.

The actor requires the low-level call's success flag to match the expected outcome. If an invalid call succeeds, the actor reverts and rolls back that call's effects, including any ETH transfer. If a valid call reverts, the actor also reports a mismatch. The harness catches the actor's revert and records the failure.

### 2.2 The reference model
These declarations and the constructor belong to `PaymentProperties`.

```solidity
enum Phase { Idle, Commit, Reveal, Complain, Resolve, End }

enum Check { Timing, Start, Commit, Reveal, Complaint, Resolution, Empty, Unresolved, Draw, Compensation, Withdrawal, Protocol }

struct Player {
    bool committed;
    bool opened;
    bool challenged;
    uint256 secret;
    uint256 opening;
    uint256 bond;
}

PaymentActor[3] private actors;
Player[3] private players;
uint256[3] private credits;

uint64 private constant PERIOD = 8;
uint8[] private order;
uint256 private fees;
uint256 private started;
bool private active;

mapping(Check => bool) private failed;

constructor() payable PaidLottery(PERIOD) {
    uint256 share = address(this).balance / actors.length;
    for (uint256 i = 0; i < actors.length; i++) {
        uint256 funding = i == actors.length - 1 ? address(this).balance : share;
        actors[i] = new PaymentActor{value: funding}();
    }
}
```

| State | What the model remembers |
|---|---|
| `players[3]` | Whether each actor committed, opened or was challenged, along with its secret, current opening and remaining bond. |
| `order` | Actor IDs in reveal order. |
| `fees` | Sum of accepted entry fees in the current round. |
| `credits[3]` | Outstanding credit owed to each actor, including amounts carried across rounds. |
| `active`, `started` | The model's own round status and start time. |
| `failed` | Failure flags that persist across rounds of the current fuzz sequence. |

The model shares the payment constants with the inherited contract and derives expected phase, eligibility, winner and settlement from its own state. `currentPhase()` uses elapsed time since `started` and the testing period `PERIOD = 8`. At elapsed times 8, 16, 24 and 32 seconds, it enters Reveal, Complain, Resolve and End respectively.

```solidity
function currentPhase() private view returns (Phase) {
    if (!active) return Phase.Idle;
    uint256 elapsed = block.timestamp - started;
    if (elapsed < PERIOD) return Phase.Commit;
    if (elapsed < 2 * PERIOD) return Phase.Reveal;
    if (elapsed < 3 * PERIOD) return Phase.Complain;
    if (elapsed < 4 * PERIOD) return Phase.Resolve;
    return Phase.End;
}
```

### 2.3 `submit()` — check when a call may succeed
```solidity
function submit(uint8 id, bytes memory data, uint256 value, Phase phase, bool valid, Check check) private returns (bool) {
    bool timely = currentPhase() == phase;
    bool expected = timely && valid;
    try actors[id].execute(data, value, expected) {
        return expected;
    } catch {
        failed[Check.Protocol] = true;
        if (!timely && phase != Phase.Idle) check = Check.Timing;
        failed[check] = true;
        return false;
    }
}
```

`submit()` computes `expected = timely && valid` and asks the selected actor to check the actual call. It returns `true` for an expected success. An expected rejection returns `false` so the action leaves the reference state alone.

On a mismatch it sets `failed[Check.Protocol]` and the action's failure flag. An out-of-phase mismatch is assigned to `Check.Timing`, except a start attempt while active, which is tracked by `Check.Start`. Reward amounts and withdrawal balance changes are checked separately after accepted calls. [Actor and harness source](../src/part2/PaymentProperties.sol)

## 3. The 7 fuzzing actions
Actor IDs are reduced modulo 3. Commit generates a hash from the fuzzed secret using `keccak256(abi.encode(secret))`. The 2 opening choices supplied by Reveal and Resolve are the secret and its bitwise complement `~secret`.

| Action | Acceptance rule | Model update after success |
|---|---|---|
| `actionStart()` | Only while idle. | Resets player records and reveal order, then records the start time. Credits carry over. |
| `actionCommit(id, secret, exact)` | In Commit, first commitment for this actor, exact entry fee. | Stores the secret and adds the payment to `fees`. |
| `actionReveal(id, correct, exact)` | In Reveal, first opening for a committer, exact bond. Either opening choice is accepted. | Records the opening and bond and appends the actor to `order`. |
| `actionComplain(who, id)` | In Complain, target has revealed an incorrect opening and has yet to be challenged. | Marks the challenge and models the movement of the observed reward from the target's bond to the caller's credit. |
| `actionResolve(id, correct)` | In Resolve, actor has an outstanding complaint and supplies the matching opening. | Replaces the opening and clears the challenge. |
| `actionEnd()` | The active round has reached End. | Models the draw or cancellation, credits bonds and either the prize or entry refunds, clears `fees` and marks the model idle. |
| `actionWithdraw(id)` | The actor has positive credit. | Checks the actor's balance increased by the full credit and clears the model credit. |

For Commit and Reveal, `amount(value, exact)` selects either the required value or an overpayment of 1 wei. This gives Echidna a reachable valid payment and a nearby invalid amount.

```solidity
function amount(uint256 value, bool exact) private pure returns (uint256) {
    return exact ? value : value + 1;
}
```

### 3.1 Start, commit and reveal
```solidity
function actionStart() external {
    if (!submit(0, abi.encodeCall(this.startLottery, ()), 0, Phase.Idle, true, Check.Start)) return;
    delete players;
    delete order;
    active = true;
    started = block.timestamp;
}

function actionCommit(uint8 id, uint256 secret, bool exact) external {
    id %= uint8(actors.length);
    Player storage player = players[id];

    uint256 value = amount(ENTRY, exact);
    bool valid = !player.committed && value == ENTRY;
    bytes32 commitment = keccak256(abi.encode(secret));

    if (!submit(id, abi.encodeCall(this.commit, (commitment)), value, Phase.Commit, valid, Check.Commit)) return;
    player.committed = true;
    player.secret = secret;
    fees += value;
}

function actionReveal(uint8 id, bool correct, bool exact) external {
    id %= uint8(actors.length);
    Player storage player = players[id];

    uint256 opening = correct ? player.secret : ~player.secret;
    uint256 value = amount(BOND, exact);
    bool valid = player.committed && !player.opened && value == BOND;

    if (!submit(id, abi.encodeCall(this.reveal, (opening)), value, Phase.Reveal, valid, Check.Reveal)) return;
    player.opened = true;
    player.opening = opening;
    player.bond = value;
    order.push(id);
}
```

### 3.2 Checking the complaint reward
```solidity
function actionComplain(uint8 who, uint8 id) external {
    id %= uint8(actors.length);
    who %= uint8(actors.length);
    Player storage player = players[id];
    bool valid = player.opened && !player.challenged && player.opening != player.secret;

    address caller = address(actors[who]);
    uint256 beforeCredit = credit[caller];

    uint256 beforeGas = gasleft();
    if (!submit(who, abi.encodeCall(this.complain, (address(actors[id]))), 0, Phase.Complain, valid, Check.Complaint)) return;
    uint256 usedGas = beforeGas - gasleft();

    player.challenged = true;
    uint256 afterCredit = credit[caller];
    if (afterCredit < beforeCredit || afterCredit - beforeCredit > player.bond) {
        failed[Check.Compensation] = true;
        return;
    }
    uint256 reward = afterCredit - beforeCredit;
    uint256 maximumRefund = tx.gasprice > GAS_RESERVE / usedGas ? GAS_RESERVE : usedGas * tx.gasprice;
    if (reward < COMPENSATION || reward > COMPENSATION + maximumRefund || (tx.gasprice != 0 && reward == COMPENSATION)) {
        failed[Check.Compensation] = true;
    }
    player.bond -= reward;
    credits[who] += reward;
}
```

The harness reads the complainant's credit before and after the call. It marks a compensation failure if the balance decreases or its increase exceeds the modeled bond. It then checks 3 conditions:
1. The increase is at least `COMPENSATION` (0.01 ETH).
2. The increase is at most `COMPENSATION` plus the smaller of the gas reserve and the gas cost measured around the whole submission.
3. If `tx.gasprice` is positive, the increase is greater than the fixed compensation.

The harness's gas measurement includes the actor call and submission overhead, whereas the lottery measures only part of `complain()`. The harness uses its wider measurement as an upper bound. After checking the increase, it uses the observed reward to update the modeled bond and credit. These checks cover charge and credit consistency and bound the refund. They leave the exact internal gas measurement to the contract.

### 3.3 Resolve the complaint
```solidity
function actionResolve(uint8 id, bool correct) external {
    id %= uint8(actors.length);
    Player storage player = players[id];

    uint256 opening = correct ? player.secret : ~player.secret;
    bool valid = player.challenged && correct;
    if (!submit(id, abi.encodeCall(this.resolve, (opening)), 0, Phase.Resolve, valid, Check.Resolution)) return;
    player.challenged = false;
    player.opening = opening;
}
```

### 3.4 Checking draw and refunds
```solidity
function complaintCount() private view returns (uint256) {
    uint256 count = 0;
    for (uint256 i = 0; i < players.length; i++) {
        if (players[i].challenged) count++;
    }
    return count;
}

function expectedWinnerId() private view returns (uint8) {
    uint256 count = order.length;
    uint256 sum;
    for (uint256 i = 0; i < count; i++) {
        sum += players[order[i]].opening % count;
    }
    return order[sum % count];
}

function actionEnd() external {
    Check outcome = Check.Draw;
    if (order.length == 0) outcome = Check.Empty;
    else if (complaintCount() != 0) outcome = Check.Unresolved;

    if (!submit(0, abi.encodeCall(this.endLottery, ()), 0, Phase.End, true, outcome)) return;
    for (uint256 i = 0; i < players.length; i++) {
        credits[i] += players[i].bond;
        players[i].bond = 0;
    }

    address expected;
    if (outcome != Check.Draw) {
        for (uint256 i = 0; i < players.length; i++) {
            if (players[i].committed) credits[i] += ENTRY;
        }
    } else {
        uint8 id = expectedWinnerId();
        credits[id] += fees;
        expected = address(actors[id]);
    }
    if (winner != expected) failed[outcome] = true;

    fees = 0;
    active = false;
}
```

At finalization the model counts unresolved challenges from its own player flags. A round with no openings or an unresolved complaint should end with the `address(0)` as winner and refund each committer. Otherwise, `expectedWinnerId()` reduces each opening modulo the reveal count before summing, then takes the sum modulo that count to index `order`. The resulting actor should receive all entry fees. In each outcome the model credits the remaining bonds.

### 3.5 Checking withdrawals
```solidity
function actionWithdraw(uint8 id) external {
    id %= uint8(actors.length);
    uint256 beforeBalance = address(actors[id]).balance;

    bool valid = credits[id] != 0;
    if (!submit(id, abi.encodeCall(this.withdraw, ()), 0, currentPhase(), valid, Check.Withdrawal)) return;
    if (address(actors[id]).balance != beforeBalance + credits[id]) failed[Check.Withdrawal] = true;
    credits[id] = 0;
}
```

`actionWithdraw()` checks the recipient's ETH balance before and after withdrawal. The independent credit model also expects a second withdrawal with no intervening credit to revert.

## 4. All 23 Echidna properties
The 17 protocol properties carry forward the Part 1 checks. The Commit and Reveal wrappers also enforce their payment rules in the expected outcomes. Some properties read persistent failure flags recorded by an action. Others compare inherited lottery state with the model each time Echidna evaluates them.

### 4.1 Protocol properties
| Protocol property | What it checks |
|---|---|
| `echidna_phase_windows` | Actions with phase restrictions are rejected outside their windows. |
| `echidna_start_only_when_idle` | Starting is accepted when idle and rejected while active. |
| `echidna_round_deadlines_match` | While active, all 5 timestamps match the model's schedule. |
| `echidna_one_commit_per_player` | The first timely commitment with the exact fee succeeds. Duplicates and the tested wrong payment are rejected. |
| `echidna_one_optimistic_reveal_per_committer` | Only a committer's first timely reveal with the exact bond succeeds, including a supplied incorrect opening. |
| `echidna_only_valid_new_complaints` | Only existing, incorrect and unchallenged openings can be challenged. |
| `echidna_only_correct_disputed_openings_resolve` | Only an outstanding complaint can be resolved, using its correct opening. |
| `echidna_empty_round_closes_without_winner` | A round with no openings can close and leaves the winner at 0. |
| `echidna_unresolved_round_has_no_winner` | A round with outstanding complaints can close and leaves the winner at 0. |
| `echidna_winner_matches_sum_mod_n` | An eligible draw closes and selects the address predicted by the model's modular sum. |
| `echidna_reveal_count_matches_current_round` | During an active round, the reveal array length matches the modeled count. |
| `echidna_reveal_order_matches_players` | During an active round, the modeled reveal order matches the corresponding addresses in the array. |
| `echidna_recorded_commitments_match_players` | During an active round, the stored commitments match the hashes of model secrets or the default hash with all bytes set to 0. |
| `echidna_complaint_flags_match_players` | During an active round, the per-player complaint flags match the model. |
| `echidna_recorded_openings_match_players` | During an active round, the stored openings match the model, including resolutions. |
| `echidna_complaint_count_matches_players` | The stored complaint count equals the number of challenged players in the model. |
| `echidna_no_winner_during_active_round` | An active round starts with a cleared winner and keeps it at the `address(0)` until settlement. |

```solidity
function echidna_phase_windows() external view returns (bool) { return !failed[Check.Timing]; }

function echidna_start_only_when_idle() external view returns (bool) { return !failed[Check.Start]; }

function echidna_round_deadlines_match() external view returns (bool) {
    return !active || (
        startTime == started
            && revealTime == started + PERIOD
            && complainTime == started + 2 * PERIOD
            && resolveTime == started + 3 * PERIOD
            && endTime == started + 4 * PERIOD
    );
}

function echidna_one_commit_per_player() external view returns (bool) { return !failed[Check.Commit]; }

function echidna_one_optimistic_reveal_per_committer() external view returns (bool) { return !failed[Check.Reveal]; }

function echidna_only_valid_new_complaints() external view returns (bool) { return !failed[Check.Complaint]; }

function echidna_only_correct_disputed_openings_resolve() external view returns (bool) { return !failed[Check.Resolution]; }

function echidna_empty_round_closes_without_winner() external view returns (bool) { return !failed[Check.Empty]; }

function echidna_unresolved_round_has_no_winner() external view returns (bool) { return !failed[Check.Unresolved]; }

function echidna_winner_matches_sum_mod_n() external view returns (bool) { return !failed[Check.Draw]; }

function echidna_reveal_count_matches_current_round() external view returns (bool) {
    return !active || revealed.length == order.length;
}

function echidna_reveal_order_matches_players() external view returns (bool) {
    if (!active) return true;
    if (revealed.length < order.length) return false;
    for (uint256 i = 0; i < order.length; i++) {
        if (revealed[i] != address(actors[order[i]])) return false;
    }
    return true;
}

function echidna_recorded_commitments_match_players() external view returns (bool) {
    if (!active) return true;
    for (uint256 i = 0; i < players.length; i++) {
        Player storage player = players[i];
        bytes32 expected = player.committed ? keccak256(abi.encode(player.secret)) : bytes32(0);
        if (participants[address(actors[i])].commitment != expected) return false;
    }
    return true;
}

function echidna_complaint_flags_match_players() external view returns (bool) {
    if (!active) return true;
    for (uint256 i = 0; i < players.length; i++) {
        if (participants[address(actors[i])].complained != players[i].challenged) return false;
    }
    return true;
}

function echidna_recorded_openings_match_players() external view returns (bool) {
    if (!active) return true;
    for (uint256 i = 0; i < players.length; i++) {
        if (participants[address(actors[i])].opening != players[i].opening) return false;
    }
    return true;
}

function echidna_complaint_count_matches_players() external view returns (bool) {
    return compCount == complaintCount();
}

function echidna_no_winner_during_active_round() external view returns (bool) {
    return !active || winner == address(0);
}
```

### 4.2 Payment properties
| Payment property | What it checks |
|---|---|
| `echidna_protocol_and_payments` | The wrappers agree with the model about which calls succeed and which revert. |
| `echidna_complaint_compensation_and_gas` | The complaint reward includes the fixed compensation and stays within the gas refund and bond bounds. |
| `echidna_withdrawals_pay_once` | Positive credit can be withdrawn in full and a withdrawal with 0 credit is rejected. |
| `echidna_pot_equals_entry_fees` | The pot matches accepted entry fees still held for the round. |
| `echidna_individual_credits` | Each actor's credit matches the model, including rewards, settlement credits and withdrawals. |
| `echidna_balance_covers_all_liabilities` | The lottery balance equals the model's pot, remaining bonds and credits combined. |

```solidity
function echidna_protocol_and_payments() external view returns (bool) { return !failed[Check.Protocol]; }

function echidna_complaint_compensation_and_gas() external view returns (bool) { return !failed[Check.Compensation]; }

function echidna_withdrawals_pay_once() external view returns (bool) { return !failed[Check.Withdrawal]; }

function echidna_pot_equals_entry_fees() external view returns (bool) { return pot == fees; }

function echidna_individual_credits() external view returns (bool) {
    for (uint256 i = 0; i < actors.length; i++) {
        if (credit[address(actors[i])] != credits[i]) return false;
    }
    return true;
}

function echidna_balance_covers_all_liabilities() external view returns (bool) {
    uint256 expected = fees;
    for (uint256 i = 0; i < actors.length; i++) expected += credits[i] + players[i].bond;
    return address(this).balance == expected;
}
```

The per-address credit property can detect an amount credited to the wrong actor even when the total ETH in the contract is correct. The balance property separately checks that the contract holds exactly the amount owed under the modeled flows.

## 5. Observed campaign results
The 2 supplied screenshots show different scroll positions in the **same completed Echidna campaign**. Together, they show all 23 named properties passing at the end of the call budget.

| Statistic | Displayed result |
|---|---:|
| Echidna version | 2.4.0 |
| Total calls | 100,000 / 100,000 |
| Configured workers shown | 4 |
| Seed | `2614981691916931734` |
| Unique instructions | 6,800 |
| Unique code hashes | 2 |
| Corpus size | 15 sequences |
| Passing properties | 23 |
| Failed properties | 0 |

These are the results recorded in the supplied screenshots. The instruction count is an absolute count, and the screenshots give no breakdown of which boundary values or payment cases were visited. Passing means the campaign reported no counterexample for the listed properties.

A separate run of the checked-in harness and YAML with Echidna 2.4.0, Solidity 0.8.25, 4 workers and the same seed also completed 100,000 calls with all 23 properties passing.

## 6. What the campaign covers
- **Actors and inputs.** The model covers 3 funded actors with payable receivers, generated matching commitments and 2 choices of opening. Its wrong-payment test uses 1 wei above the required amount for each deposit.
- **Gas reimbursement.** The compensation property checks bounds on the observed reward. It uses a wider gas measurement than the contract and shares the contract's payment constants.
- **Withdrawals.** The actors accept ETH, so the campaign exercises successful transfers and rejection when credit is 0. Rejecting receivers and callback behavior are outside the modeled cases.
- **Accounting and scale.** The balance equality assumes ETH enters through the modeled calls. The campaign uses a fixed eight-second period and 3 participants, giving evidence for those sequences and inputs.

## 7. Actual Echidna results on `PaidLottery.sol` (with YAML) screenshots
<img src="../src/part2/1.png" alt="Part 2 Echidna results, upper portion of the property list" width="1000">
<img src="../src/part2/2.png" alt="Part 2 Echidna results, lower portion of the property list" width="1000">