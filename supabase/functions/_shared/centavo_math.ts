// Gene - Dec, 25, 2026: exact integer-centavo math matching Dart centavo_math.dart

/** Rounds a number to the nearest integer with ties rounded half away from zero. */
export function roundHalfAwayFromZero(value: number): number {
  if (!Number.isFinite(value)) return 0;
  // Nudge by 1e-9 so exact decimal halves like 10.005 * 100 (1000.4999999999999)
  // round away from zero instead of falling below .5 in IEEE-754.
  const eps = 1e-9;
  return value >= 0
    ? Math.floor(value + 0.5 + eps)
    : Math.ceil(value - 0.5 - eps);
}

/** Converts a PHP peso amount to exact integer centavos. */
export function toCentavos(amount: number): number {
  return roundHalfAwayFromZero(amount * 100);
}

/** Converts integer centavos back to a 2-decimal number. */
export function fromCentavos(cents: number): number {
  if (cents === 0) return 0;
  return Number((cents / 100).toFixed(2));
}

/** Multiplies a centavo unit cost by a quantity with half-away-from-zero rounding. */
export function multiplyCentsByQty(unitCents: number, qty: number): number {
  return roundHalfAwayFromZero(unitCents * qty);
}

/** Applies a rate in basis points (e.g. 1200 = 12%, 2000 = 20%) to baseCents. */
export function applyBasisPointsCents(
  baseCents: number,
  basisPoints: number,
): number {
  const cleanBase = Math.trunc(baseCents);
  const cleanBp = Math.trunc(basisPoints);
  if (cleanBase === 0 || cleanBp === 0) return 0;
  const product = BigInt(cleanBase) * BigInt(cleanBp);
  return Number(
    product >= 0n
      ? (product + 5000n) / 10000n
      : -((-product + 5000n) / 10000n),
  );
}

/** Strips 12% VAT from a VAT-inclusive centavo amount using exact integer math. */
export function removeVatInclusiveCents(inclusiveCents: number): number {
  const clean = Math.trunc(inclusiveCents);
  if (clean === 0) return 0;
  const scaled = BigInt(clean) * 100n;
  return Number(
    scaled >= 0n ? (scaled + 56n) / 112n : -((-scaled + 56n) / 112n),
  );
}

/** Converts a fractional rate like 0.05 or 0.12 into integer basis points (500, 1200). */
export function rateToBasisPoints(rate: number): number {
  return roundHalfAwayFromZero(rate * 10000);
}
