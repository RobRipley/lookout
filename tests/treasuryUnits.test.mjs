import assert from 'node:assert/strict';
import test from 'node:test';
import { formatUnits, parseUnits } from '../src/treasuryUnits.mjs';

test('exact treasury amounts round trip without floating-point rounding', () => {
  assert.equal(parseUnits('0.000000000001', 12), 1n);
  assert.equal(parseUnits('0.12345678', 8), 12_345_678n);
  assert.equal(formatUnits(10_000_000_000_001n, 12), '10.000000000001');
  assert.equal(formatUnits(50_000_000n, 8), '0.5');
  assert.equal(formatUnits(0n, 12), '0');
});

test('ambiguous and over-precision payment amounts are rejected', () => {
  for (const input of ['', '1e-3', '-1', '0.000000001', '1,000', '1.']) {
    assert.equal(parseUnits(input, 8), null);
  }
});
