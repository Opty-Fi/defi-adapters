// test/1_ethereum/convex.finance/ConvexFinanceAdapter.behavior.ts

import { expect } from "chai";
import { ethers } from "hardhat";
import { ConvexFinanceAdapter } from "../../types/ConvexFinanceAdapter";
import { SignerWithAddress } from "@nomiclabs/hardhat-ethers/signers";

const CURVE_POOL_ADDRESS = "0x454246e8dE596A683A866594652A12E6D8Fd76C8"; // Example Curve Pool Address
const CVX_TOKEN_ADDRESS = "0x4e3FBD56CD56C3e84BC2931A213564D83C8ACff9"; // Example CVX Token Address

describe("ConvexFinanceAdapter", function () {
  let adapter: ConvexFinanceAdapter;
  let owner: SignerWithAddress;
  let user: SignerWithAddress;

  beforeEach(async function () {
    [owner, user] = await ethers.getSigners();
    const ConvexFinanceAdapterFactory = await ethers.getContractFactory("ConvexFinanceAdapter");
    adapter = await ConvexFinanceAdapterFactory.deploy(CURVE_POOL_ADDRESS, CVX_TOKEN_ADDRESS);
    await adapter.deployed();
  });

  it("should deposit CVX tokens and emit Deposit event", async function () {
    const cvxToken = await ethers.getContractAt("IERC20", CVX_TOKEN_ADDRESS);
    const amount = ethers.utils.parseEther("100");

    // Transfer CVX tokens to user
    await cvxToken.transfer(user.address, amount);

    // Approve adapter to spend user's CVX tokens
    await cvxToken.connect(user).approve(adapter.address, amount);

    // Deposit CVX tokens
    await expect(adapter.connect(user).depositCVX(amount))
      .to.emit(adapter, "Deposit")
      .withArgs(user.address, amount);

    // Check user's balance in adapter
    const userBalance = await adapter.balanceOf(user.address);
    expect(userBalance).to.equal(amount);
  });
});