# Solidity — Keywords and Programming Cheat Sheet
Solidity is a statically typed, object-oriented programming language used to develop **smart contracts** on Ethereum and other Ethereum Virtual Machine (EVM) compatible blockchains.

This guide covers the most important keywords, data types, built-in functions and global variables in Solidity 0.8.x, organized by category. Some advanced features require newer compiler and EVM versions.

---

## 1. Contract structure
| Keyword | What it does | What it is used for |
|---|---|---|
| `pragma` | Specifies compiler directives | Defining compatible compiler versions |
| `solidity` | Identifies the language version directive | Setting Solidity version requirements |
| `contract` | Defines a smart contract | Creating blockchain applications |
| `constructor` | Executes once during deployment | Initializing contract variables |
| `import` | Imports other Solidity files | Reusing external code |
| `interface` | Defines a contract interface | Interacting with other contracts |
| `library` | Defines reusable library code | Sharing functionality |
| `abstract` | Declares an abstract contract | Creating base contracts that cannot be deployed directly |
| `is` | Defines inheritance | Inheriting another contract's functionality |

### Example
```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract MyContract {
    uint256 public number;

    constructor(uint256 _number) {
        number = _number;
    }
}
```

The `pragma solidity ^0.8.20` directive allows compatible compiler versions from 0.8.20 up to, but not including, 0.9.0.

---

## 2. Data types
| Keyword / Type | Description | Example |
|---|---|---|
| `uint` | Unsigned 256-bit integer | `uint amount = 100;` |
| `uint256` | Unsigned 256-bit integer | `uint256 supply = 1000;` |
| `uint8` | Unsigned integer from 0 to 255 | `uint8 age = 25;` |
| `int` | Signed 256-bit integer | `int temperature = -10;` |
| `int256` | Signed 256-bit integer | `int256 value = -500;` |
| `bool` | Boolean value | `bool active = true;` |
| `address` | 20-byte Ethereum address | `address owner;` |
| `address payable` | Address that can receive ETH through certain Solidity methods | `address payable receiver;` |
| `string` | Text | `string name = "Token";` |
| `bytes` | Dynamic byte array | `bytes data;` |
| `bytes32` | Fixed-size 32-byte value | `bytes32 hash;` |
| `enum` | Custom set of possible values | `enum Status {Pending, Done}` |
| `struct` | Custom structured data type | `struct User {...}` |
| `mapping` | Key-value data structure | `mapping(address => uint256)` |
| `type` | Defines user-defined value types or accesses type information | `type Price is uint256;` |

### Integer sizes
| Type | Minimum | Maximum |
|---|---:|---:|
| `uint8` | 0 | 255 |
| `uint16` | 0 | 65,535 |
| `uint32` | 0 | 4,294,967,295 |
| `uint256` | 0 | 2²⁵⁶ − 1 |
| `int8` | -128 | 127 |
| `int256` | −2²⁵⁵ | 2²⁵⁵ − 1 |

Solidity does not support ordinary floating-point arithmetic like Python or JavaScript. Financial calculations generally use integers with a defined decimal precision.

---

## 3. Visibility keywords
Visibility determines where functions and state variables can be accessed.

| Keyword | Same contract | Inherited contract | External caller |
|---|:---:|:---:|:---:|
| `public` | Yes | Yes | Yes |
| `private` | Yes | No | No |
| `internal` | Yes | Yes | No |
| `external` | Via `this` | Via `this` | Yes |

`external` applies to functions, not state variables. Public state variables are accessible externally through their automatically generated getter functions.

### Example
```solidity
contract Visibility {
    uint256 public balance;
    uint256 private secret;
    uint256 internal counter;

    function deposit() external {
        balance += 100;
    }

    function reset() private {
        balance = 0;
    }
}
```

**Important:** `private` does not mean confidential. Blockchain data can still be inspected externally.

---

## 4. Data location keywords
Solidity distinguishes where data is stored, especially for reference types such as arrays, strings and structs.

| Keyword | Description | Used for |
|---|---|---|
| `storage` | Persistent contract data | Balances, ownership, contract state |
| `memory` | Temporary, mutable data | Calculations and temporary objects |
| `calldata` | Read-only function input data | Efficient handling of input parameters |

### Example
```solidity
contract DataLocation {
    string public name = "Ethereum";

    function update(string calldata _name) external {
        name = _name;
    }

    function getName() public view returns (string memory) {
        return name;
    }
}
```

### Storage vs memory vs calldata
| Property | `storage` | `memory` | `calldata` |
|---|---|---|---|
| Persistent | Yes | No | No |
| Modifiable | Yes | Yes | No |
| Relative gas cost | Generally high | Lower | Often lowest for inputs |
| Lifetime | Contract state | Execution context | Call context |

Understanding these 3 keywords is essential for writing gas-efficient smart contracts.

---

## 5. Function keywords
| Keyword | Description | Used for |
|---|---|---|
| `function` | Declares a function | Implementing contract logic |
| `return` | Returns a value | Providing function output |
| `returns` | Declares return types | Defining expected output |
| `view` | Allows reading but not modifying state | Reading balances and variables |
| `pure` | Prevents reading or modifying contract state | Mathematical calculations |
| `payable` | Allows ETH to accompany a call | Payments and deposits |
| `modifier` | Defines reusable execution logic | Access control and validation |
| `_` | Marks where the function body executes inside a modifier | Controlling execution order |
| `receive` | Handles calls with empty calldata when defined | Receiving ETH |
| `fallback` | Handles unmatched function calls (or empty calldata when no receive function exists) | Default handling and proxies |

### Function anatomy
```solidity
function getBalance() public view returns (uint256) {
    return address(this).balance;
}
```

| Part | Meaning |
|---|---|
| `function` | Function declaration |
| `getBalance()` | Function name and parameters |
| `public` | Visibility |
| `view` | State mutability |
| `returns (uint256)` | Return type declaration |

### Pure function
```solidity
function add(uint256 a, uint256 b)
    public
    pure
    returns (uint256)
{
    return a + b;
}
```

### Payable function
```solidity
function deposit() external payable {
    // The contract can receive ETH.
}
```

### Receive and fallback functions
A call with empty calldata runs `receive()` when it is present. `PaymentActor` uses an empty body to accept ETH from lottery withdrawals. [PaymentActor source](../src/part2/PaymentProperties.sol#L15)

```solidity
receive() external payable {}
```

A contract can use `fallback()` to handle calls whose selector matches no function. This example explicitly rejects those calls.

```solidity
fallback() external {
    revert("Unknown function");
}
```

### Function comparison
| Function type | Read state | Modify state | Accept ETH |
|---|:---:|:---:|:---:|
| Default (nonpayable) | Yes | Yes | No |
| `view` | Yes | No | No |
| `pure` | No | No | No |
| `payable` | Yes | Yes | Yes |

---

## 6. Variable declaration keywords
| Keyword | Description | Used for |
|---|---|---|
| `constant` | Value fixed at compile time | Mathematical constants and fixed parameters |
| `immutable` | Value becomes fixed after construction | Owner addresses and deployment configuration |
| `delete` | Resets a variable to its default value | Clearing stored values |

```solidity
contract Variables {
    uint256 public constant MAX_SUPPLY = 10000;
    address public immutable owner;
    uint256 public counter;

    constructor() {
        owner = msg.sender;
    }

    function reset() external {
        delete counter;
    }
}
```

Both `constant` and `immutable` can reduce gas consumption compared with ordinary state variables.

---

## 7. Control flow keywords
| Keyword | Description | Used for |
|---|---|---|
| `if` | Executes code if a condition is true | Conditional logic |
| `else` | Executes alternative code | Handling alternative conditions |
| `for` | Repeats code using a loop | Iterating over arrays |
| `while` | Repeats while a condition is true | Conditional loops |
| `do` | Executes a loop body at least once | Post-condition loops |
| `break` | Terminates a loop | Stopping iteration |
| `continue` | Skips the current iteration | Filtering items |
| `return` | Exits a function | Returning results |
| `try` | Attempts an external call or contract creation | Error handling |
| `catch` | Handles failures from `try` | Recovering from external call errors |

### Condition
```solidity
if (balance >= amount) {
    balance -= amount;
} else {
    revert("Insufficient balance");
}
```

### Loop
```solidity
for (uint256 i = 0; i < 10; i++) {
    counter++;
}
```

**Warning:** Large or unbounded loops can consume too much gas and cause transactions to fail.

---

## 8. Error handling
| Keyword / Function | Description | Used for |
|---|---|---|
| `require()` | Checks whether a condition is true | Input validation and permissions |
| `revert()` | Aborts execution and reverses state changes in the failing call | Handling errors |
| `assert()` | Checks an internal invariant | Detecting programming errors |
| `error` | Declares a custom error | Gas-efficient error reporting |
| `try` | Attempts an external operation | Handling external failures |
| `catch` | Catches supported external errors | Error recovery |

### Require
```solidity
require(msg.sender == owner, "Not authorized");
```

### Revert
```solidity
if (amount == 0) {
    revert("Invalid amount");
}
```

### Custom error
```solidity
error Unauthorized(address caller);

function restricted() external view {
    if (msg.sender != owner) {
        revert Unauthorized(msg.sender);
    }
}
```

### Assert
```solidity
assert(totalSupply <= MAX_SUPPLY);
```

Use `require` or custom errors for expected failures. Use `assert` for conditions that should never be false in correctly written code.

---

## 9. Global variables
These are built-in variables rather than language keywords. They provide information about the blockchain, transactions and current execution.

| Variable | Description | Used for |
|---|---|---|
| `msg.sender` | Immediate caller address | Authentication and ownership |
| `msg.value` | ETH supplied to the current call, in wei | Payments |
| `msg.data` | Complete call input data | Low-level call handling |
| `msg.sig` | First 4 bytes of calldata | Function selectors |
| `block.timestamp` | Current block's Unix timestamp | Deadlines and time locks |
| `block.number` | Current block number | Block-based logic |
| `block.chainid` | Current blockchain identifier | Chain identification |
| `block.basefee` | Block base fee | Gas calculations |
| `block.prevrandao` | Consensus-provided randomness-related value | Randomness-related applications |
| `block.coinbase` | Current block's fee recipient | Block information |
| `block.gaslimit` | Current block gas limit | Gas-related logic |
| `tx.origin` | Original transaction sender | Transaction information |
| `tx.gasprice` | Transaction gas price | Gas-related calculations |
| `this` | Current contract instance | Referencing the contract |
| `gasleft()` | Remaining execution gas | Gas monitoring |
| `blockhash()` | Hash of an eligible recent block | Blockchain information |

### Understanding `msg.sender` and `tx.origin`
```text
User wallet --> Contract A --> Contract B
```

Inside Contract B, assuming ordinary external calls:
| Variable | Value |
|---|---|
| `msg.sender` | Contract A |
| `tx.origin` | User wallet |

```solidity
address public owner;

constructor() {
    owner = msg.sender;
}
```

**Security rule:** Use `msg.sender`, not `tx.origin`, for authorization. Do not rely on block timestamps or `block.prevrandao` alone for secure, high-value randomness.

---

## 10. Arrays and mappings
| Keyword / Property | Description | Used for |
|---|---|---|
| `mapping` | Associates keys with values | User balances and permissions |
| `[]` | Declares an array | Storing collections |
| `push()` | Adds an element to a dynamic storage array | Expanding collections |
| `pop()` | Removes the last element of a dynamic storage array | Removing elements |
| `length` | Returns the array size | Iteration and validation |
| `delete` | Resets an element or supported collection | Clearing values |
| `new` | Creates contracts or dynamic memory arrays | Allocating objects |

### Mapping
```solidity
mapping(address => uint256) public balances;

function deposit() external payable {
    balances[msg.sender] += msg.value;
}
```

Example mapping: address → balance (in wei for the example above).

| Address | Balance |
|---|---:|
| `0xA1...F2` | 100 |
| `0xB3...C4` | 250 |
| `0xD5...E6` | 500 |
| `0xF7...A8` | 0 |

Mappings do not have a built-in length or a native way to enumerate their keys. Unassigned keys return the default value of the value type.

### Dynamic array
```solidity
uint256[] public numbers;

function addNumber(uint256 number) external {
    numbers.push(number);
}

function removeLast() external {
    numbers.pop();
}
```

### Fixed-size array
```solidity
uint256[5] public numbers;
```

### Nested mapping
```solidity
mapping(address => mapping(address => uint256))
    public allowances;
```

Nested mappings are commonly used in ERC-20 token contracts to track spending allowances.

---

## 11. Structs and enums
| Keyword | Description | Used for |
|---|---|---|
| `struct` | Groups multiple variables into a custom type | Users, orders, proposals, assets |
| `enum` | Defines a finite set of named states | Voting states, order status |

### Struct
```solidity
struct User {
    string name;
    uint256 balance;
    bool active;
}

mapping(address => User) public users;
```

### Enum
```solidity
enum Status {
    Pending,
    Approved,
    Rejected
}

Status public currentStatus = Status.Pending;
```
Example state machine (transitions must be implemented in functions):
```text
             Pending (0)
              /      \
     Approved (1)   Rejected (2)
```

---

## 12. Events and logging
| Keyword | Description | Used for |
|---|---|---|
| `event` | Declares a blockchain event | Recording contract activity |
| `emit` | Produces an event log | Notifying external applications |
| `indexed` | Makes an event parameter searchable as a topic | Filtering logs |
| `anonymous` | Omits the event signature topic | Specialized event logging |

```solidity
event Deposit(
    address indexed user,
    uint256 amount
);

function deposit() external payable {
    emit Deposit(msg.sender, msg.value);
}
```

Events are particularly useful for decentralized applications (DApps), blockchain explorers and transaction monitoring.

---

## 13. Modifiers and access control
A modifier allows you to reuse logic before or after a function executes.

```solidity
contract AccessControl {
    address public owner;

    constructor() {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    function restrictedFunction()
        external
        onlyOwner
    {
        // Only the owner can execute this.
    }
}
```

### Modifier execution flow
```text
Call restrictedFunction()
           |
   msg.sender == owner?
       /          \
     Yes           No
      |             |
Execute function   Revert
body at _          (access denied)
      |
   Success
```

Common modifier names include:
- `onlyOwner` — Restricts access to the owner.
- `nonReentrant` — Protects against certain reentrancy attacks.
- `whenNotPaused` — Prevents execution while paused.
- `onlyAdmin` — Restricts access to administrators.
- `onlyRole` — Implements role-based access control.

These are not native Solidity keywords. They are developer-defined modifiers, often provided by libraries such as OpenZeppelin.

---

## 14. Inheritance and object-oriented programming
| Keyword | Description | Used for |
|---|---|---|
| `is` | Inherits another contract | Code reuse |
| `virtual` | Allows a function to be overridden | Extensible contracts |
| `override` | Overrides inherited functionality | Custom implementations |
| `super` | Accesses inherited implementations | Reusing parent logic |
| `abstract` | Defines a non-deployable base contract | Contract architecture |
| `interface` | Declares an external contract API | Interoperability |
| `library` | Defines reusable functionality | Modular development |
| `using` | Attaches functions to a type | Extending type functionality |
| `for` | Specifies the target type in `using` | Library integration |

### Inheritance example
```solidity
contract Parent {
    function getValue()
        public
        pure
        virtual
        returns (uint256)
    {
        return 10;
    }
}

contract Child is Parent {
    function getValue()
        public
        pure
        override
        returns (uint256)
    {
        return 20;
    }
}
```

### Interface example
```solidity
interface IERC20 {
    function transfer(
        address to,
        uint256 amount
    ) external returns (bool);

    function balanceOf(address account)
        external
        view
        returns (uint256);
}
```

Interfaces allow contracts to interact without needing the complete implementation of the other contract. This is a partial ERC-20 interface for illustration.

### Library example
```solidity
library Math {
    function double(uint256 value)
        internal
        pure
        returns (uint256)
    {
        return value * 2;
    }
}

contract Calculator {
    using Math for uint256;

    function calculate(uint256 value)
        external
        pure
        returns (uint256)
    {
        return value.double();
    }
}
```

---

## 15. Ethereum units and time units
### Currency units
| Keyword | Value |
|---|---|
| `wei` | 1 wei |
| `gwei` | 10⁹ wei |
| `ether` | 10¹⁸ wei |

```solidity
uint256 price = 1 ether;
uint256 gasPrice = 20 gwei;
uint256 minimum = 100 wei;
```

### Time units
| Keyword | Equivalent |
|---|---:|
| `seconds` | 1 second |
| `minutes` | 60 seconds |
| `hours` | 3,600 seconds |
| `days` | 86,400 seconds |
| `weeks` | 604,800 seconds |

```solidity
uint256 deadline = block.timestamp + 7 days;
```

### Ethereum unit conversion reference
| ETH | Gwei | Wei |
|---:|---:|---:|
| 1 | 1,000,000,000 | 1,000,000,000,000,000,000 |
| 0.001 | 1,000,000 | 1,000,000,000,000,000 |
| 0.000000001 | 1 | 1,000,000,000 |
| 0.000000000000000001 | 0.000000001 | 1 |

---

## 16. ETH transfers and low-level calls
These are address properties and methods, not reserved language keywords.

| Method | Description | Used for |
|---|---|---|
| `balance` | Returns an address's ETH balance | Checking funds |
| `transfer()` | Transfers ETH with a limited gas stipend and reverts on failure | Legacy ETH transfers |
| `send()` | Transfers ETH with a limited gas stipend and returns success status | Legacy ETH transfers |
| `call()` | Executes a low-level external call | ETH transfers and contract interactions |
| `delegatecall()` | Executes external code in the calling contract's context | Upgradeable proxies |
| `staticcall()` | Executes a read-only external call | Low-level queries |
| `code` | Returns contract bytecode | Inspecting deployed code |
| `codehash` | Returns an account's code hash | Code verification |

### Reading a balance
```solidity
uint256 balance = address(this).balance;
```

### Sending ETH
The lottery uses `call{value: amount}("")` to send ETH with empty calldata. `withdraw()` checks and clears the credit before the call, then checks the transfer result. [Paid Lottery guide](paid_lottery_guide.md#7-withdraw--claim-a-credit)

```solidity
function withdraw() external {
    uint256 amount = credit[msg.sender];
    require(amount != 0);
    credit[msg.sender] = 0;
    (bool paid,) = payable(msg.sender).call{value: amount}("");
    require(paid);
}
```

`call` is generally preferred over the older `transfer` and `send` methods when sending ETH, provided you implement appropriate security protections.

**Warning:** External calls can introduce reentrancy vulnerabilities. Always carefully control when state changes occur.

---

## 17. Cryptography and ABI functions
| Function | Description | Used for |
|---|---|---|
| `keccak256()` | Calculates a Keccak-256 hash | Hashing and identifiers |
| `sha256()` | Calculates a SHA-256 hash | Cryptographic operations |
| `ripemd160()` | Calculates a RIPEMD-160 hash | Cryptographic compatibility |
| `ecrecover()` | Recovers an address from a signature | Signature verification |
| `abi.encode()` | Encodes values using ABI rules | Structured data encoding |
| `abi.encodePacked()` | Encodes values compactly | Compact hashing |
| `abi.decode()` | Decodes ABI-encoded data | Reading encoded data |
| `abi.encodeWithSignature()` | Encodes a function call using its signature | Low-level contract calls |
| `abi.encodeWithSelector()` | Encodes a call using a function selector | Contract interactions |
| `abi.encodeCall()` | Encodes a type-checked function call | Safer call encoding |

### Hashing example
```solidity
bytes32 hash = keccak256(
    abi.encode(msg.sender, amount)
);
```

Be careful when using `abi.encodePacked()` with multiple dynamic values because different inputs can produce identical packed encodings.

---

## 18. Advanced keywords
| Keyword / Function | Description | Used for |
|---|---|---|
| `assembly` | Allows inline Yul code | Low-level EVM operations |
| `unchecked` | Disables arithmetic overflow checks inside a block | Carefully controlled optimizations |
| `new` | Creates a contract or memory array | Factory contracts and allocation |
| `transient` | Stores supported state values until the transaction ends | Temporary transaction-level state |
| `selfdestruct` | Transfers remaining ETH with restricted contract-deletion behavior | Deprecated legacy functionality |

### Unchecked arithmetic
```solidity
unchecked {
    counter++;
}
```

By default, Solidity 0.8.x checks arithmetic overflow and underflow. `unchecked` disables these checks for supported arithmetic operations inside its block.

Advanced features such as `transient` depend on compiler and EVM compatibility. You should learn these only after understanding the fundamental concepts.

---

## 19. Operators
### Arithmetic operators
| Operator | Meaning | Example |
|---|---|---|
| `+` | Addition | `a + b` |
| `-` | Subtraction | `a - b` |
| `*` | Multiplication | `a * b` |
| `/` | Division | `a / b` |
| `%` | Remainder | `a % b` |
| `**` | Exponentiation | `a ** b` |
| `++` | Increment | `a++` |
| `--` | Decrement | `a--` |

### Comparison operators
| Operator | Meaning |
|---|---|
| `==` | Equal to |
| `!=` | Not equal to |
| `>` | Greater than |
| `<` | Less than |
| `>=` | Greater than or equal to |
| `<=` | Less than or equal to |

### Logical operators
| Operator | Meaning |
|---|---|
| `&&` | Logical AND |
| `\|\|` | Logical OR |
| `!` | Logical NOT |
| `? :` | Ternary conditional |

### Bitwise operators
| Operator | Meaning |
|---|---|
| `&` | Bitwise AND |
| `\|` | Bitwise OR |
| `^` | Bitwise XOR |
| `~` | Bitwise NOT |
| `<<` | Left shift |
| `>>` | Right shift |

### Assignment operators
| Operator | Equivalent |
|---|---|
| `=` | `a = b` |
| `+=` | `a = a + b` |
| `-=` | `a = a - b` |
| `*=` | `a = a * b` |
| `/=` | `a = a / b` |
| `%=` | `a = a % b` |

---

## 20. Complete practical smart contract
The following educational contract combines many of the keywords covered above into a simple ETH vault.

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract SimpleVault {

    address public immutable owner;

    mapping(address => uint256) public balances;

    bool public paused;

    error Unauthorized();
    error InsufficientBalance();
    error InvalidAmount();
    error ContractPaused();
    error TransferFailed();

    event Deposit(
        address indexed user,
        uint256 amount
    );

    event Withdrawal(
        address indexed user,
        uint256 amount
    );

    constructor() {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) {
            revert Unauthorized();
        }
        _;
    }

    modifier whenNotPaused() {
        if (paused) {
            revert ContractPaused();
        }
        _;
    }

    function deposit()
        external
        payable
        whenNotPaused
    {
        if (msg.value == 0) {
            revert InvalidAmount();
        }

        balances[msg.sender] += msg.value;

        emit Deposit(msg.sender, msg.value);
    }

    function withdraw(uint256 amount)
        external
        whenNotPaused
    {
        if (amount == 0) {
            revert InvalidAmount();
        }

        if (balances[msg.sender] < amount) {
            revert InsufficientBalance();
        }

        balances[msg.sender] -= amount;

        (bool success, ) =
            payable(msg.sender).call{value: amount}("");

        if (!success) {
            revert TransferFailed();
        }

        emit Withdrawal(msg.sender, amount);
    }

    function getBalance()
        external
        view
        returns (uint256)
    {
        return balances[msg.sender];
    }

    function getVaultBalance()
        external
        view
        returns (uint256)
    {
        return address(this).balance;
    }

    function setPaused(bool status)
        external
        onlyOwner
    {
        paused = status;
    }
}
```

### Keywords used in this contract
| Keyword | Purpose |
|---|---|
| `contract` | Creates the vault |
| `immutable` | Fixes the owner's address after deployment |
| `mapping` | Stores individual balances |
| `constructor` | Initializes ownership |
| `modifier` | Implements reusable restrictions |
| `error` | Defines custom errors |
| `event` | Declares deposit and withdrawal logs |
| `emit` | Records user activity |
| `payable` | Allows ETH deposits |
| `external` | Exposes functions to callers |
| `view` | Reads balances without modifying state |
| `revert` | Aborts invalid operations |
| `msg.sender` | Identifies the caller |
| `msg.value` | Determines the deposit amount |
| `call` | Transfers ETH to the withdrawing user |

### Checks-Effects-Interactions pattern
This example uses the **Checks-Effects-Interactions pattern**:
1. **Checks:** Validate input and permissions.
2. **Effects:** Update contract state.
3. **Interactions:** Perform external calls.

This pattern helps prevent reentrancy vulnerabilities. The example is intended for learning and has not been compiled, tested or audited for production use.

Some shorter snippets in this guide are illustrative fragments rather than complete standalone contracts.