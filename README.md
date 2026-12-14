<div align="center">

# 🎟️ Optimistic Lottery
**An Ethereum lottery in Solidity, tested with Echidna.** Players commit to secret numbers, reveal them, and have time to challenge incorrect openings before the draw. Part 1 repairs the starter contract. Part 2 adds entry fees, complaint rewards, and withdrawals.

![Language](https://img.shields.io/badge/Language-Solidity-363636?style=flat-square)
![Platform](https://img.shields.io/badge/Platform-Ethereum-627eea?style=flat-square)
![Testing](https://img.shields.io/badge/Testing-Echidna-orange?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-lightgrey?style=flat-square)

</div>

---

## 🚀 What it does
- **Part 1 · Free lottery.** The repaired contract enforces phase deadlines and allows one commitment and one reveal per address per round. It validates complaints and resolutions, closes rounds without a winner when necessary, and clears participant state before the next round. [Starter contract](src/part1/before/OptLotteryBEFORE.sol) · [Repaired contract](src/part1/after/OptLotteryAFTER.sol)
- **Part 2 · Paid lottery.** Players pay an entry fee to commit and post a bond to reveal. Valid complaints are paid from the challenged player's bond. The winner receives the entry pot, and recipients claim their credits with `withdraw()`. [Paid contract](src/part2/PaidLottery.sol)
- **Property-based testing.** Echidna generates call sequences that each harness forwards through three actor contracts. The harnesses derive commitments from fuzzed secrets, submit matching or deliberately incorrect openings, and check outcomes and contract state against a reference model. The paid harness also checks rewards, refunds, accounting, and withdrawals. [Part 1 harness](src/part1/LotteryProperties.sol) · [Part 2 harness](src/part2/PaymentProperties.sol)

---

## 🗂️ Project structure
```text
.
├── README.md
├── LICENSE
├── docs/                         # assignment, property report, and walkthroughs
└── src/
    ├── part1/
    │   ├── before/               # original OptLottery and baseline screenshots
    │   ├── after/                # repaired OptLottery and passing screenshot
    │   ├── LotteryProperties.sol # free lottery harness
    │   └── echidna.yaml
    └── part2/
        ├── PaidLottery.sol
        ├── PaymentProperties.sol # paid lottery harness
        ├── echidna.yaml
        └── 1.png, 2.png           # two views of the same campaign
```

The documentation includes the assignment, an analysis of the baseline counterexamples, and walkthroughs of the repairs and payment model. [Assignment](docs/assignment.md) · [Property report](docs/lottery_property_report.md) · [Documentation index](docs/README.md)

---

## ⚙️ Setup and testing
The contracts declare `pragma solidity ^0.8.22`. The macOS setup below uses Homebrew and selects Solidity 0.8.39, the compiler used to check the current files with Echidna 2.4.0. [Setup guide](docs/echidna_guide.md#1-setup-on-macos)

```sh
brew install echidna uv
uv venv --python 3.14 .venv
source .venv/bin/activate
uv pip install solc-select
solc-select use 0.8.39 --always-install
solc --version
echidna --version
```

Run the campaigns from the repository root. Each YAML configuration sets a budget of 100,000 calls and sequences of up to 100 calls. The paid harness uses simulated ETH in Echidna's local EVM. [Part 1 configuration](src/part1/echidna.yaml) · [Part 2 configuration](src/part2/echidna.yaml)

```sh
# Part 1 · Repaired free lottery
echidna src/part1/LotteryProperties.sol --contract LotteryProperties --config src/part1/echidna.yaml

# Part 2 · Paid lottery
echidna src/part2/PaymentProperties.sol --contract PaymentProperties --config src/part2/echidna.yaml
```

The checked-in Part 1 harness targets the repaired contract. The baseline campaign used an earlier harness adapted to the starter contract's storage. [Baseline campaign guide](docs/echidna_guide.md#14-actual-echidna-results-on-optlotterybeforesol-with-yaml)

### 🧪 Campaign results
| Saved campaign | Passed | Failed | Evidence |
| --- | ---: | ---: | --- |
| Part 1 · Starter contract | 2 | 15 | [Baseline screenshots](docs/echidna_guide.md#15-actual-echidna-results-on-optlotterybeforesol-with-yaml-screenshots) |
| Part 1 · Repaired contract | 17 | 0 | [Repaired campaign screenshot](src/part1/after/1.png) |
| Part 2 · Paid lottery | 23 | 0 | [Screenshot 1](src/part2/1.png) · [Screenshot 2](src/part2/2.png) |

Fresh 100,000-call campaigns passed all **17** Part 1 properties and all **22** properties in the current paid harness. [Part 2 testing guide](docs/echidna_part2_guide.md)

---

## 🔬 How a round works
Deploy `OptLottery` from `after/` or deploy `PaidLottery` with a positive phase duration `p` in seconds. Anyone can call `startLottery()` while the contract is idle. If the round starts at timestamp `t`, it progresses through these windows.

| Phase | Time window | Call and behavior |
| --- | --- | --- |
| Commit | `t ≤ timestamp < t + p` | Compute `keccak256(abi.encode(secret))` off-chain for a secret `uint256`. Submit the hash with `commit(bytes32)`. |
| Reveal | `t + p ≤ timestamp < t + 2p` | Call `reveal(uint256)` from the same address. The contract stores the opening and records the reveal order. |
| Complain | `t + 2p ≤ timestamp < t + 3p` | Anyone can call `complain(address)`. The contract checks the disputed opening against its commitment and records a complaint if the hashes differ. |
| Resolve | `t + 3p ≤ timestamp < t + 4p` | A challenged player calls `resolve(uint256)` with the matching opening to clear the complaint. |
| End | `timestamp ≥ t + 4p` | Anyone can call `endLottery()` to close the active round. |

A round with zero reveals or an unresolved complaint ends without a winner. Otherwise, the sum of the stored openings modulo the number of revealers gives the winning index in reveal order, starting at zero. [Free lottery walkthrough](docs/lottery_after_guide.md) · [Paid lottery walkthrough](docs/paid_lottery_guide.md)

### 💰 Paid lottery settlement
| Action | ETH handling |
| --- | --- |
| Commit | Send exactly **0.1 ETH** to enter. Every accepted entry fee goes into the pot. |
| Reveal | Send exactly **0.02 ETH** as a bond. |
| Valid complaint | Credit the caller **0.01 ETH** plus measured gas at `tx.gasprice`, with the gas refund capped at **0.01 ETH**. Both amounts come from the challenged player's bond. |
| End | Credit the pot to the winner, or refund all committers' entry fees if the round has no winner. Credit each revealer's remaining bond in either case. |
| Withdraw | Call `withdraw()` to claim the caller's full available credit. Credits carry across rounds. |

### 📖 Example
Alice, Bob, and Carol each pay 0.1 ETH to commit. Alice reveals `4` and then Bob reveals `7`, each posting a 0.02 ETH bond. Carol skips the reveal. With no outstanding complaints, the winning index is `(4 + 7) % 2 = 1`, so Bob gets the **0.30 ETH pot**. Alice and Bob also get their bonds back. Alice can withdraw **0.02 ETH** and Bob can withdraw **0.32 ETH**.

---

## ⚠️ Notes & limitations
- **Optimistic verification.** The draw can include incorrect openings that nobody challenges. Participants can also influence the outcome by choosing whether to reveal.
- **On-chain gas costs.** Finalization and next-round cleanup iterate over participant lists. Their gas costs grow with the size of the round.
- **Contract interface.** Starting and closing a round require transactions. The winner is stored internally and the contracts expose no winner getter or event.
- **Test scope.** The harnesses use three actors and eight-second phases. The paid harness tests exact deposits and one-wei overpayments with actors that accept withdrawals.

---
## 👥 Authors
Optimistic-Lottery was designed and built by:
- **[LM-official](https://github.com/LM-official)**
- **[Pierba](https://github.com/Pierba)**

---

## 📄 License
Released under the MIT License. See [LICENSE](LICENSE).