// Gene - Dec, 25, 2026: exact integer-centavo math helpers for BIR EIS tax and CAS accounting

/// Rounds [value] to the nearest integer with ties rounded half away from zero.
int roundHalfAwayFromZero(double value) {
  if (value.isNaN || value.isInfinite) return 0;
  // Nudge by 1e-9 so exact decimal halves like 10.005 * 100 (1000.4999999999999)
  // round cleanly away from zero instead of falling below .5 in IEEE-754.
  const eps = 1e-9;
  return value >= 0 ? (value + 0.5 + eps).floor() : (value - 0.5 - eps).ceil();
}

/// Converts a PHP peso amount to exact integer centavos.
int toCentavos(double amount) => roundHalfAwayFromZero(amount * 100.0);

/// Converts integer centavos back to a 2-decimal double.
double fromCentavos(int cents) => cents / 100.0;

/// Multiplies a centavo unit cost by a quantity (up to 4 decimal places) with half-away-from-zero rounding.
int multiplyCentsByQty(int unitCents, double qty) {
  return roundHalfAwayFromZero(unitCents * qty);
}

/// Applies a rate in basis points (e.g. 1200 = 12%, 2000 = 20%, 100 = 1%) to [baseCents].
int applyBasisPointsCents(int baseCents, int basisPoints) {
  if (baseCents == 0 || basisPoints == 0) return 0;
  final product = baseCents * basisPoints;
  return product >= 0
      ? (product + 5000) ~/ 10000
      : -((-product + 5000) ~/ 10000);
}

/// Strips 12% VAT from a VAT-inclusive centavo amount (dividing by 1.12 using exact integer math).
int removeVatInclusiveCents(int inclusiveCents) {
  if (inclusiveCents == 0) return 0;
  final scaled = inclusiveCents * 100;
  return scaled >= 0 ? (scaled + 56) ~/ 112 : -((-scaled + 56) ~/ 112);
}

/// Converts a fractional rate like 0.05 or 0.12 into integer basis points (500, 1200).
int rateToBasisPoints(double rate) => roundHalfAwayFromZero(rate * 10000.0);
