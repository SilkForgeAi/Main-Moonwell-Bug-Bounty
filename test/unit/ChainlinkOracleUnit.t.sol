// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.19;

import {Test} from "@forge-std/Test.sol";
import {ChainlinkOracle} from "@protocol/oracles/ChainlinkOracle.sol";
import {MToken} from "@protocol/MToken.sol";
import {MockChainlinkOracle} from "@test/mock/MockChainlinkOracle.sol";
import {MockERC20Decimals} from "@test/mock/MockERC20Decimals.sol";
import {Comptroller} from "@protocol/Comptroller.sol";
import {MErc20Immutable} from "@test/mock/MErc20Immutable.sol";
import {WhitePaperInterestRateModel} from "@protocol/irm/WhitePaperInterestRateModel.sol";

contract ChainlinkOracleUnitTest is Test {
    ChainlinkOracle oracle;
    MockChainlinkOracle feed;
    MockERC20Decimals underlying;
    MockMTokenLike mToken;

    Comptroller comptroller;
    MockERC20Decimals collateralToken;
    MockERC20Decimals borrowToken;
    MockChainlinkOracle collateralFeed;
    MockChainlinkOracle borrowFeed;
    MErc20Immutable mTokenCollateral;
    MErc20Immutable mTokenBorrow;
    WhitePaperInterestRateModel irModel;

    function setUp() public {
        oracle = new ChainlinkOracle("NATIVE_UNUSED");
        underlying = new MockERC20Decimals("Underlying", "TEST", 18);
        feed = new MockChainlinkOracle(1234e8, 8);

        // Register feed by underlying symbol.
        oracle.setFeed("TEST", address(feed));

        mToken = new MockMTokenLike(address(underlying), "mTEST");
    }

    function testUnderlyingPriceAcceptsStaleAnsweredInRound() public {
        // Simulate stale Chainlink data: answeredInRound < roundId.
        feed.set(2, 1234e8, block.timestamp, block.timestamp, 1);

        uint256 price = oracle.getUnderlyingPrice(MToken(address(mToken)));

        // Price should be returned even though answeredInRound < roundId.
        // This demonstrates missing stale-data validation in ChainlinkOracle.
        assertEq(price, 1234e18, "unexpected price");
    }

    function testBorrowAllowedWithStaleOracleData() public {
        comptroller = new Comptroller();
        comptroller._setPriceOracle(oracle);

        collateralToken = new MockERC20Decimals("Collateral", "COLL", 18);
        borrowToken = new MockERC20Decimals("Borrow", "BORR", 18);

        collateralFeed = new MockChainlinkOracle(100e8, 8);
        borrowFeed = new MockChainlinkOracle(1e8, 8);

        // Register feeds by symbol
        oracle.setFeed("COLL", address(collateralFeed));
        oracle.setFeed("BORR", address(borrowFeed));

        irModel = new WhitePaperInterestRateModel(0.1e18, 0.45e18);

        mTokenCollateral = new MErc20Immutable(
            address(collateralToken),
            comptroller,
            irModel,
            1e18,
            "mCOLL",
            "mCOLL",
            8,
            payable(address(this))
        );
        mTokenBorrow = new MErc20Immutable(
            address(borrowToken),
            comptroller,
            irModel,
            1e18,
            "mBORR",
            "mBORR",
            8,
            payable(address(this))
        );

        comptroller._supportMarket(mTokenCollateral);
        comptroller._supportMarket(mTokenBorrow);
        comptroller._setCollateralFactor(mTokenCollateral, 0.5e18);

        // Provide liquidity to borrow market
        borrowToken.mint(address(this), 10_000e18);
        borrowToken.approve(address(mTokenBorrow), 10_000e18);
        mTokenBorrow.mint(10_000e18);

        // Supply collateral
        collateralToken.mint(address(this), 100e18);
        collateralToken.approve(address(mTokenCollateral), 100e18);
        mTokenCollateral.mint(100e18);
        address[] memory markets = new address[](1);
        markets[0] = address(mTokenCollateral);
        comptroller.enterMarkets(markets);

        // Set stale data: answeredInRound < roundId, but price still accepted
        collateralFeed.set(2, 100e8, block.timestamp, block.timestamp, 1);

        // Borrow should succeed using stale collateral price
        uint256 borrowAmount = 4_000e18;
        uint err = mTokenBorrow.borrow(borrowAmount);
        assertEq(err, 0, "borrow failed");
    }
}

contract MockMTokenLike {
    address public immutable underlying;
    string public symbol;

    constructor(address _underlying, string memory _symbol) {
        underlying = _underlying;
        symbol = _symbol;
    }
}
