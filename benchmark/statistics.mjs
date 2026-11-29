function medianInterval(samples, alpha) {
  const sorted = [...samples].sort((left, right) => left - right);
  const n = sorted.length, middle = Math.floor(n / 2);
  if (!n || !(alpha > 0 && alpha < 1) || sorted.some(value => !Number.isFinite(value) || value <= 0)) return null;
  const weights = Array(middle + 1).fill(0);
  weights[middle] = 1;
  for (let index = middle; index > 0; index--) weights[index - 1] = weights[index] * index / (n - index + 1);
  const total = 2 * weights.reduce((sum, weight) => sum + weight, 0) - (n % 2 === 0 ? 1 : 0);
  let cumulative = 0, rank = 0;
  for (const weight of weights) {
    cumulative += weight;
    if (2 * cumulative / total > alpha) break;
    rank++;
  }
  return rank ? { lower: sorted[rank - 1], upper: sorted[n - rank], rank } : null;
}

function fixedSamples(timing, minimum) {
  const values = timing?.raw_ns;
  if (!Array.isArray(values) || !Number.isSafeInteger(timing.target_samples) || timing.target_samples < minimum ||
      timing.samples !== timing.target_samples || values.length !== timing.samples ||
      values.some(value => !Number.isFinite(value) || value <= 0)) return null;
  const sorted = [...values].sort((left, right) => left - right);
  const middle = Math.floor(sorted.length / 2);
  const median = sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
  return Math.abs(median - timing.median_ns) <= Math.max(median, timing.median_ns) * 1e-12 ? sorted : null;
}

function compareTimings(julia, cordis, comparisons, minimum = 30, alpha = 0.05) {
  const native = fixedSamples(julia, minimum), upstream = fixedSamples(cordis, minimum);
  const perMedianAlpha = alpha / (2 * comparisons);
  const nativeInterval = native && medianInterval(native, perMedianAlpha);
  const upstreamInterval = upstream && medianInterval(upstream, perMedianAlpha);
  if (!nativeInterval || !upstreamInterval) return { direction: 'unverified', confidence_interval: null };
  const lower = upstreamInterval.lower / nativeInterval.upper;
  const upper = upstreamInterval.upper / nativeInterval.lower;
  return { direction: lower > 1 ? 'faster' : upper < 1 ? 'slower' : 'inconclusive', confidence_interval: { lower, upper },
    julia_median_interval_ns: nativeInterval, cordis_median_interval_ns: upstreamInterval };
}

export { medianInterval, compareTimings };
