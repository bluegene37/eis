// Gene - Dec, 25, 2026: unit tests for integer-centavo rounding, basis points, and VAT strip helpers
import {
  applyBasisPointsCents,
  fromCentavos,
  multiplyCentsByQty,
  rateToBasisPoints,
  removeVatInclusiveCents,
  roundHalfAwayFromZero,
  toCentavos,
} from '../_shared/centavo_math.ts';
import { assertEquals } from './assert.ts';

Deno.test('roundHalfAwayFromZero handles ties and IEEE-754 half boundary', () => {
  assertEquals(roundHalfAwayFromZero(0.5), 1);
  assertEquals(roundHalfAwayFromZero(-0.5), -1);
  assertEquals(roundHalfAwayFromZero(10.005 * 100), 1001);
  assertEquals(roundHalfAwayFromZero(-10.005 * 100), -1001);
  assertEquals(roundHalfAwayFromZero(Number.NaN), 0);
  assertEquals(roundHalfAwayFromZero(Number.POSITIVE_INFINITY), 0);
});

Deno.test('toCentavos and fromCentavos round-trip PHP amounts cleanly', () => {
  assertEquals(toCentavos(1234.56), 123456);
  assertEquals(toCentavos(10.005), 1001);
  assertEquals(toCentavos(-250.125), -25013);
  assertEquals(fromCentavos(123456), 1234.56);
  assertEquals(fromCentavos(0), 0);
});

Deno.test('multiplyCentsByQty multiplies fractional quantities without drift', () => {
  assertEquals(multiplyCentsByQty(1005, 1.5), 1508);
  assertEquals(multiplyCentsByQty(3333, 3), 9999);
});

Deno.test('applyBasisPointsCents applies tax and discount rates with half-up integer math', () => {
  assertEquals(applyBasisPointsCents(10000, 1200), 1200);
  assertEquals(applyBasisPointsCents(105, 2000), 21);
  assertEquals(applyBasisPointsCents(102, 250), 3);
  assertEquals(applyBasisPointsCents(-102, 250), -3);
  assertEquals(applyBasisPointsCents(0, 1200), 0);
});

Deno.test('removeVatInclusiveCents strips 12% VAT cleanly', () => {
  assertEquals(removeVatInclusiveCents(11200), 10000);
  assertEquals(removeVatInclusiveCents(560000), 500000);
  assertEquals(removeVatInclusiveCents(0), 0);
});

Deno.test('rateToBasisPoints converts fractional rates to integer bps', () => {
  assertEquals(rateToBasisPoints(0.12), 1200);
  assertEquals(rateToBasisPoints(0.05), 500);
  assertEquals(rateToBasisPoints(0.025), 250);
  assertEquals(rateToBasisPoints(0.15), 1500);
});
