export function formatUnits(value, decimals) {
  const raw = value.toString().padStart(decimals + 1, '0');
  const fraction = raw.slice(-decimals).replace(/0+$/, '');
  return fraction ? `${raw.slice(0, -decimals)}.${fraction}` : raw.slice(0, -decimals);
}

export function parseUnits(input, decimals) {
  const value = input.trim();
  if (value.length > 30 || !/^[0-9]+(?:\.[0-9]+)?$/.test(value)) return null;
  const [whole, fraction = ''] = value.split('.');
  if (fraction.length > decimals) return null;
  return BigInt(whole + fraction.padEnd(decimals, '0'));
}
