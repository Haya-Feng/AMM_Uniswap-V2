// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract AMM is ERC20, ReentrancyGuard {
    using SafeERC20 for IERC20;

    address public token0;
    address public token1;

    uint256 public reserve0;
    uint256 public reserve1;

    uint256 public constant MINIMUM_LIQUIDITY = 10 ** 3;
    uint256 public constant FEE = 30;
    uint256 public totalFee;

    uint256 public liquidity;

    // 用户存款映射
    struct Deposit {
        uint256 amount0;
        uint256 amount1;
        uint256 time;
    }

    mapping(address => Deposit) public userDeposits;

    event Mint(address indexed sender, uint256 amount0, uint256 amount1);
    event Burn(address indexed sender, uint256 amount0, uint256 amount1);
    event DepositRecorded(
        address indexed sender,
        uint256 amount0,
        uint256 amount1
    );
    event Swap(address indexed sender,uint256 amount0In,uint256 amount1In,uint256 amount0Out, uint256 amount1Out, address to);

    constructor(address _token0, address _token1) ERC20("AMM-LP", "LP") {
        token0 = _token0;
        token1 = _token1;
    }

    function deposit(uint256 amount0, uint256 amount1) external nonReentrant {
        require(amount0 > 0 || amount1 > 0, "INVALID_DEPOSIT");
        IERC20(token0).safeTransferFrom(msg.sender, address(this), amount0);
        IERC20(token1).safeTransferFrom(msg.sender, address(this), amount1);

        userDeposits[msg.sender] = Deposit({
            amount0: userDeposits[msg.sender].amount0 + amount0,
            amount1: userDeposits[msg.sender].amount1 + amount1,
            time: block.timestamp
        });
        emit DepositRecorded(msg.sender, amount0, amount1);
    }

    function mint(address to) external nonReentrant {
        // 获取当前储备量
        (uint256 _reserve0, uint256 _reserve1) = (reserve0, reserve1);

        // 计算实际余额
        uint256 balance0 = IERC20(token0).balanceOf(address(this));
        uint256 balance1 = IERC20(token1).balanceOf(address(this));

        // 用户存入量
        uint256 amount0 = userDeposits[to].amount0;
        uint256 amount1 = userDeposits[to].amount1;

        // 创始人存币（永久锁定）
        if (totalSupply() == 0) {
            liquidity = sqrt(amount0 * amount1) - MINIMUM_LIQUIDITY;
            _mint(address(0), MINIMUM_LIQUIDITY);
        } else {
            // 非首次添加 （按比例发LP）
            liquidity = min(
                (amount0 * totalSupply()) / _reserve0,
                (amount1 * totalSupply()) / _reserve1
            );
        }

        require(liquidity > 0, "LP FAIL");

        // 给用户发 LP 代币
        _mint(to, liquidity);

        // 更新储备量
        _update(balance0, balance1);
        emit Mint(to, amount0, amount1);
    }

    function burn(address to) external nonReentrant {
        //获取用户的lp代币数量
        uint256 userLp = balanceOf(to);

        //获取当前资金池token余额
        uint256 Banlance0 = IERC20(token0).balanceOf(address(this));
        uint256 Banlance1 = IERC20(token1).balanceOf(address(this));

        //计算占比 (用户 LP 数量 / LP 总供应量) × 资金池 token0 总量
        uint256 amount0 = (userLp * Banlance0) / totalSupply();
        uint256 amount1 = (userLp * Banlance1) / totalSupply();

        //返还
        IERC20(token0).safeTransferFrom(address(this), to, amount0);
        IERC20(token1).safeTransferFrom(address(this), to, amount1);

        //销毁lp数量
        _transfer(to, address(this), userLp);
        _burn(address(this), userLp);

        //更新储备量
        _update(Banlance0 - amount0, Banlance1 - amount1);

        //emit
        emit Burn(to, amount0, amount1);
    }

    function swap(
        uint256 amount0Out,
        uint256 amount1Out,
        address to
    ) external nonReentrant {
        require(amount0Out > 0 || amount1Out > 0, "INSUFFICIENT_OUTPUT_AMOUNT");
        require(
            amount0Out < reserve0 && amount1Out < reserve1,
            "INSUFFICIENT_LIQUIDITY"
        );

        //合约当前2Token储备量
        uint256 balance0 = IERC20(token0).balanceOf(address(this));
        uint256 balance1 = IERC20(token1).balanceOf(address(this));

        //计算用户输入2Token
        uint256 amount0In = balance0 > reserve0 - amount0Out
            ? balance0 - (reserve0 - amount0Out)
            : 0;
        uint256 amount1In = balance1 - reserve1 > 0 ? balance1 - (reserve1 - amount1Out) : 0;

        require(amount0In>0||amount1In>0,"FUCK_INPUT");

        uint256 fee0 = (amount0In * FEE) / 10000;
        uint256 fee1 = (amount1In * FEE) / 10000;
        totalFee += fee0 + fee1;

        //减去手续费
        uint256 balance0Ad = balance0 - fee0;
        uint256 balance1Ad = balance1 - fee1;
        //滑点保护 x*y=k
        require(balance0Ad * balance1Ad >= reserve0 * reserve1, "K!!!!");

        //转账
        if(amount0Out > 0) IERC20(token0).safeTransferFrom(address(this),to,amount0Out);
        if(amount1Out > 0) IERC20(token1).safeTransferFrom(address(this),to,amount1Out);

        //更新储备量

        _update(balance0, balance1);

        //emit
        emit Swap(msg.sender,amount0In,amount1In,amount0Out, amount1Out, to);
    }

    function sqrt(uint256 y) private pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) {
                z = x;
                x = (y / x + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
    }

    function min(uint256 a, uint256 b) private pure returns (uint256) {
        return a < b ? a : b;
    }

    function _update(uint256 balance0, uint256 balance1) private {
        reserve0 = balance0;
        reserve1 = balance1;
    }
}
