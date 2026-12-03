/** The Unichain Sepolia (1301) deployment, as recorded in docs/testnet.md. All of ours are verified on Sourcify. */
export const HOOK = "0xd4Fd642B45F5b21559755fE5a8cb3e0f0EBD68A0";

export type Contract = { name: string; address: string; note: string; verified: boolean };

export const coreContracts: Contract[] = [
  { name: "MandateHook", address: HOOK, note: "The hook and the vault: shares, intents, receipts", verified: true },
  { name: "MandateLens", address: "0x03b0765a0Dd1Ca80F6B6E0B005d3e39e3dF5A3eE", note: "Read-only views: NAV, slots, oracle tick", verified: true },
  { name: "Chainlink ETH/USD", address: "0xd9c93081210dFc33326B2af4C2c11848095E6a9a", note: "Price feed the guard checks against", verified: false },
  { name: "v4 PoolManager", address: "0x00B036B58a818B1BC34d502D3fE730Db729e62AC", note: "Uniswap v4 singleton on Unichain Sepolia", verified: false },
  { name: "WETH", address: "0x4200000000000000000000000000000000000006", note: "Pool token 0", verified: false },
  { name: "Mock USDC", address: "0xD2F513572C259682ABfb58951115b628F457f91F", note: "Pool token 1 (ours, 6 decimals)", verified: true },
];

export const libraries: Contract[] = [
  ["BoundsCheck", "0x509F9Ee61d31563ebbA1F90aF184aF373a4cB068", "Every mandate bound, before the pool is touched"],
  ["IntentSig", "0x19Cc8610BD22129248e0845e842f4Bb335d98203", "EIP-712 signature check, EOA or ERC-1271"],
  ["PriceGuard", "0x037379713804081860660Da1B5305F6f0589c9De", "Spot vs block open, block open vs Chainlink"],
  ["ReceiptOps", "0x2d384434638523513A3CD4b1e650688D12b22e08", "Settles a receipt: act minus cf"],
  ["ReceiptMath", "0x7EcB832fed8D00d8A1a501513AA30609e54D1ba6", "Receipt arithmetic"],
  ["RebalanceOps", "0x5bd5002Bd63eF3fD9eaC45802dD36BAc548a58bb", "The move: source out, target in, snapshot"],
  ["Valuation", "0xCb69E21A9045a4AA1F386fA7769279c6Ca2eF00E", "Token amounts valued at one price"],
  ["VaultOps", "0x11B9C5959dbD2B73DEb665c7457cd86Ea23eAbFc", "Deposits and withdrawals, pro rata in kind"],
  ["SlotOps", "0x192EAE40BAC6B83C14B5A6d5722A85ED5b46Cb65", "The four liquidity slots"],
  ["PassiveOps", "0x7a06EfF9583a3a65De8e855ab9eFf4AD9d16FBA7", "Passive fallback and redeploy"],
  ["TokenOps", "0x44526F31a85632d12e32284C04e842213eDAcD53", "Settle and take with the PoolManager"],
  ["TrackRecord", "0x5274eFe1f2463b4979A03bc3a841141aedE389c0", "Checkpoints and the high-water mark"],
].map(([name, address, note]) => ({ name, address, note, verified: true }));

export const sourcifyUrl = (a: string) => `https://repo.sourcify.dev/1301/${a}`;
