/**
 * The integer maths the bound pre-check and the deposit quote need, mirroring the contract (src/libraries/Valuation.sol
 * and BoundsCheck.sol) with the same rounding. getSqrtPriceAtTick and the amount deltas are TypeScript ports of
 * Uniswap v4-core TickMath and SqrtPriceMath (https://github.com/Uniswap/v4-core, MIT).
 */
export const Q96 = 1n << 96n;
export const MIN_TICK = -887272;
export const MAX_TICK = 887272;
export const IDLE = 255;

export const divUp = (a: bigint, b: bigint) => (a + b - 1n) / b;

const factors = [
  0xfff97272373d413259a46990580e213an, 0xfff2e50f5f656932ef12357cf3c7fdccn, 0xffe5caca7e10e4e61c3624eaa0941cd0n,
  0xffcb9843d60f6159c9db58835c926644n, 0xff973b41fa98c081472e6896dfb254c0n, 0xff2ea16466c96a3843ec78b326b52861n,
  0xfe5dee046a99a2a811c461f1969c3053n, 0xfcbe86c7900a88aedcffc83b479aa3a4n, 0xf987a7253ac413176f2b074cf7815e54n,
  0xf3392b0822b70005940c7a398e4b70f3n, 0xe7159475a2c29b7443b29c7fa6e889d9n, 0xd097f3bdfd2022b8845ad8f792aa5825n,
  0xa9f746462d870fdf8a65dc1f90e061e5n, 0x70d869a156d2a1b890bb3df62baf32f7n, 0x31be135f97d08fd981231505542fcfa6n,
  0x9aa508b5b7a84e1c677de54f3e99bc9n, 0x5d6af8dedb81196699c329225ee604n, 0x2216e584f5fa1ea926041bedfe98n,
  0x48a170391f7dc42444e8fa2n,
];

export function sqrtPriceAtTick(tick: number): bigint {
  const abs = Math.abs(tick);
  if (!Number.isInteger(tick) || abs > MAX_TICK) throw new RangeError(`tick ${tick} is out of range`);
  let r = abs & 1 ? 0xfffcb933bd6fad37aa2d162d1a594001n : 1n << 128n;
  factors.forEach((f, i) => {
    if (abs & (2 << i)) r = (r * f) >> 128n;
  });
  if (tick > 0) r = ((1n << 256n) - 1n) / r;
  return divUp(r, 1n << 32n);
}

/** Token amounts of `liquidity` in [lower, upper] at sqrtP. roundUp: what the pool charges; down: what it pays out. */
export function amountsForLiquidity(sqrtP: bigint, lower: number, upper: number, liquidity: bigint, roundUp = false): [bigint, bigint] {
  const a = sqrtPriceAtTick(lower);
  const b = sqrtPriceAtTick(upper);
  const amount0 = (lo: bigint) => {
    const n = (liquidity << 96n) * (b - lo);
    return roundUp ? divUp(divUp(n, b), lo) : n / b / lo;
  };
  const amount1 = (hi: bigint) => {
    const n = liquidity * (hi - a);
    return roundUp ? divUp(n, Q96) : n / Q96;
  };
  if (sqrtP <= a) return [amount0(a), 0n];
  if (sqrtP < b) return [amount0(sqrtP), amount1(sqrtP)];
  return [0n, amount1(b)];
}

/** Valuation.value: (a0, a1) in token1 units at sqrtP. */
export const valueInToken1 = (a0: bigint, a1: bigint, sqrtP: bigint) => (((a0 * sqrtP) / Q96) * sqrtP) / Q96 + a1;

/** The reverse for one side: how much token0 is worth `v` token1 units at sqrtP. */
export const token1InToken0 = (v: bigint, sqrtP: bigint) => (v * Q96 * Q96) / (sqrtP * sqrtP);

export type SlotState = { tickLower: number; tickUpper: number; liquidity: bigint };

export function nav(slots: readonly SlotState[], idle0: bigint, idle1: bigint, sqrtP: bigint): bigint {
  let a0 = idle0;
  let a1 = idle1;
  for (const s of slots) {
    if (s.liquidity === 0n) continue;
    const [x, y] = amountsForLiquidity(sqrtP, s.tickLower, s.tickUpper, s.liquidity);
    a0 += x;
    a1 += y;
  }
  return valueInToken1(a0, a1, sqrtP);
}

/** BoundsCheck.checkBudget: value moved as bps of NAV, rounded UP against the curator (steering 19). */
export const movedBpsOf = (valueMoved: bigint, navValue: bigint) => divUp(valueMoved * 10_000n, navValue);
